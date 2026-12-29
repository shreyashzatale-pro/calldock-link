package local.calldock.link;

import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicBoolean;
import javax.net.ssl.*;

/** One pinned TLS connection. Everything except call events and user actions is idle. */
final class Link implements AutoCloseable {
    static final int PORT=47681;
    interface Phone {
        int current();
        boolean outbound();
        boolean perform(String action,String number);
        void connected(boolean yes);
    }
    static String hex(byte[] raw) {
        StringBuilder b=new StringBuilder();
        for(byte v: raw) b.append(String.format(Locale.US,"%02x",v&255));
        return b.toString();
    }
    static String hash(byte[] raw) throws GeneralSecurityException {
        return hex(MessageDigest.getInstance("SHA-256").digest(raw));
    }
    static String random() { byte[] b=new byte[32]; new SecureRandom().nextBytes(b); return hex(b); }
    static String authHash(String text) throws GeneralSecurityException {return hash(text.getBytes(StandardCharsets.US_ASCII));}
    static String read(InputStream in) throws IOException {
        StringBuilder s=new StringBuilder();
        for(int i=0;i<150;i++){
            int v=in.read();
            if(v=='\n')return s.toString();
            if(v<32 || v>126)throw new EOFException();
            s.append((char)v);
        }
        throw new IOException("Long line");
    }
    static boolean dialable(String n) { return n.matches("(?:\\+91)?[6-9][0-9]{9}"); }
    final Phone phone;
    final SSLServerSocket server;
    private final byte[] expected;
    private final Semaphore slots=new Semaphore(4);
    private final AtomicBoolean stopped=new AtomicBoolean();
    private final Set<SSLSocket> clients=Collections.synchronizedSet(new HashSet<SSLSocket>());
    private final ExecutorService output=new ThreadPoolExecutor(1,1,0,TimeUnit.MILLISECONDS,
        new ArrayBlockingQueue<Runnable>(32),new ThreadPoolExecutor.DiscardOldestPolicy());
    private SSLSocket owner;
    private String addresses="";
    synchronized void addresses(String text){
        if(text==null || text.equals(addresses) || text.length()>750 || !text.matches("[0-9A-Fa-f:. ]*"))return;
        addresses=text;
        if(!text.isEmpty())say("ADDR "+addresses);
    }
    private int state=-1;
    private boolean multiple;
    private long rev=0, lastCommand=0;
    Link(SSLContext ctx,int port,String authHash,Phone p) throws Exception {
        expected=authHash.getBytes(StandardCharsets.US_ASCII); phone=p;
        server=(SSLServerSocket)ctx.getServerSocketFactory().createServerSocket();
        server.setReuseAddress(true);
        List<String> modes=new ArrayList<>();
        for(String s:server.getSupportedProtocols())
            if("TLSv1.3".equals(s)||"TLSv1.2".equals(s)) modes.add(s);
        server.setEnabledProtocols(modes.toArray(new String[0]));
        server.bind(new InetSocketAddress(port),5);
    }
    void serve() throws IOException {
        long window=System.nanoTime(); int count=0;
        while(!stopped.get()){
            final SSLSocket s=(SSLSocket)server.accept();
            if(stopped.get()){drop(s);break;}
            long now=System.nanoTime();
            if(now-window>10_000_000_000L){window=now;count=0;}
            if(++count>12 || !slots.tryAcquire()){drop(s);continue;}
            clients.add(s);
            new Thread(()->{try{session(s);}catch(Exception ignored){}
                finally{ synchronized(Link.this){if(owner==s){owner=null;phone.connected(false);}}
                    clients.remove(s);drop(s);slots.release(); }},"CallDock TLS").start();
        }
    }
    private static void drop(Socket s){ if(s!=null)try{s.close();}catch(Exception ignored){} }
    private synchronized void say(String line) {
        final SSLSocket s=owner;
        if(s==null || stopped.get()) return;
        output.execute(()->{
            if(stopped.get())return;
            try{ OutputStream o=s.getOutputStream();o.write((line+"\n").getBytes(StandardCharsets.US_ASCII));o.flush(); }
            catch(Exception e){drop(s);}
        });
    }
    private void session(SSLSocket s) throws Exception {
        s.setSoTimeout(7000);s.startHandshake();s.setSoTimeout(3500);
        BufferedInputStream in=new BufferedInputStream(s.getInputStream(),512);
        String auth=read(in);
        if(!auth.matches("LINK [0-9a-f]{64}") || !MessageDigest.isEqual(expected,
            authHash(auth.substring(5)).getBytes(StandardCharsets.US_ASCII)))return;
        synchronized(this){
            if(stopped.get()) return;
            SSLSocket old=owner;owner=s; if(old!=null)drop(old);
            phone.connected(true); rev++;
            refresh(phone.current()); report();if(!addresses.isEmpty())say("ADDR "+addresses);
        }
        s.setSoTimeout(210000);
        while(!stopped.get()){
            String line=read(in);
            synchronized(this) {
                if(owner!=s || stopped.get()) return;
                if(line.equals("PING"))say("PONG");
                else execute(line);
            }
        }
    }
    private void refresh(int v){
        if(state!=v){
            if(state==2 && v==1)multiple=true;
            if(v==0)multiple=false;
            state=v;rev++;
        }
    }
    synchronized void event(int v) {
        if(stopped.get())return;
        refresh(v);report();
    }
    private void report(){say("STATE "+rev+" "+(multiple?3:state)+" "+(phone.outbound()?1:0));}
    private void execute(String line) {
        String[] a=line.split(" ",-1);
        refresh(phone.current());
        if(a.length<2 || !a[1].equals(Long.toString(rev)) || multiple || state<0) {
            say("NO STALE");report();return;
        }
        boolean dial=a[0].equals("DIAL");
        boolean ok=(dial && a.length==3 && dialable(a[2]) && state==0 && phone.outbound())
            || (a.length==2 && state==1 && (a[0].equals("ANSWER")||a[0].equals("DECLINE")))
            || (a.length==2 && state==2 && a[0].equals("END"));
        long now=System.nanoTime();
        if(!ok || (lastCommand!=0 && now-lastCommand<900_000_000L)){say("NO BLOCKED");report();return;}
        lastCommand=now; rev++;
        boolean done=false;
        try{done=phone.perform(a[0],dial?a[2]:"");}catch(RuntimeException ignored){}
        say(done?"SENT":"NO PHONE");
        refresh(phone.current());report();
    }
    public synchronized void close() {
        if(stopped.getAndSet(true))return;
        try{server.close();}catch(IOException ignored){}
        synchronized(clients){for(SSLSocket s:clients)drop(s);}
        owner=null;output.shutdownNow();
    }
}
