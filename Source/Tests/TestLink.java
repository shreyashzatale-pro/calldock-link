package local.calldock.link;
import java.io.*;
import java.net.*;
import java.security.*;
import java.security.cert.X509Certificate;
import java.util.*;
import javax.net.ssl.*;
import java.nio.charset.StandardCharsets;

public final class TestLink {
    static int checks=0;
    static void check(boolean x){if(!x)throw new AssertionError("check "+(checks+1));checks++;}
    static final class Sim implements Link.Phone{
        int s=0; boolean dial=false; int count=0;
        public int current(){return s;}
        public boolean outbound(){return dial;}
        public void connected(boolean yes){}
        public boolean perform(String a,String n){
            count++;
            if(a.equals("DIAL")||a.equals("ANSWER"))s=2;else s=0;
            return true;
        }
    }
    static void send(SSLSocket sock,String s)throws Exception{
        sock.getOutputStream().write((s+"\n").getBytes(StandardCharsets.US_ASCII));sock.getOutputStream().flush();
    }
    public static void main(String[] args)throws Exception{
        KeyStore keys=KeyStore.getInstance("PKCS12");char[] pass="test-only".toCharArray();
        try(InputStream f=new FileInputStream(args[0])){keys.load(f,pass);}
        KeyManagerFactory km=KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());km.init(keys,pass);
        SSLContext server=SSLContext.getInstance("TLS");server.init(km.getKeyManagers(),null,null);
        TrustManagerFactory tm=TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());tm.init(keys);
        SSLContext client=SSLContext.getInstance("TLS");client.init(null,tm.getTrustManagers(),null);
        Sim sim=new Sim();
        String token=Link.random();
        check(Link.dialable("+919876543210")&&Link.dialable("9000001234"));
        check(!Link.dialable("112") && !Link.dialable("*123#") && !Link.dialable("+440000000000"));
        check(!Link.dialable("9000001234\n")&&!Link.dialable("1234567890"));
        try(Link link=new Link(server,0,Link.authHash(token),sim)){
            Thread t=new Thread(()->{try{link.serve();}catch(IOException e){}});t.setDaemon(true);t.start();
            int port=link.server.getLocalPort();
            String addr=args.length>1?args[1]:"::1";
            try(SSLSocket bad=(SSLSocket)client.getSocketFactory().createSocket(InetAddress.getByName(addr),port)){
                bad.setSoTimeout(3000);send(bad,"LINK "+Link.random());
                check(bad.getInputStream().read()==-1);check(sim.count==0);
            }
            try(SSLSocket s=(SSLSocket)client.getSocketFactory().createSocket(InetAddress.getByName(addr),port)){
                s.setSoTimeout(4000);send(s,"LINK "+token);
                InputStream in=s.getInputStream();
                check(Link.read(in).equals("STATE 2 0 0"));
                send(s,"PING");check(Link.read(in).equals("PONG"));
                link.addresses("2001:db8::21 192.168.43.1");
                check(Link.read(in).equals("ADDR 2001:db8::21 192.168.43.1"));
                link.addresses("192.168.43.1\nEND 1");send(s,"PING");check(Link.read(in).equals("PONG"));
                send(s,"DIAL 2 +919876543210");check(Link.read(in).equals("NO BLOCKED"));Link.read(in);
                sim.s=1;link.event(1);check(Link.read(in).equals("STATE 3 1 0"));
                send(s,"ANSWER 2");check(Link.read(in).equals("NO STALE"));Link.read(in);check(sim.count==0);
                send(s,"ANSWER 3");check(Link.read(in).equals("SENT"));check(Link.read(in).equals("STATE 5 2 0"));
                send(s,"ANSWER 3");check(Link.read(in).equals("NO STALE"));Link.read(in);check(sim.count==1);
                Thread.sleep(1050);send(s,"END 5");check(Link.read(in).equals("SENT"));check(Link.read(in).equals("STATE 7 0 0"));
                sim.s=1;link.event(1);check(Link.read(in).equals("STATE 8 1 0"));
                Thread.sleep(1020);send(s,"DECLINE 8");check(Link.read(in).equals("SENT"));check(Link.read(in).equals("STATE 10 0 0"));
                sim.dial=true;link.event(0);check(Link.read(in).equals("STATE 10 0 1"));
                send(s,"DIAL 10 112");check(Link.read(in).equals("NO BLOCKED"));Link.read(in);
                Thread.sleep(1100);send(s,"DIAL 10 +919876543210");check(Link.read(in).equals("SENT"));
                check(Link.read(in).equals("STATE 12 2 1"));check(sim.count==4);
                sim.s=1;link.event(1);check(Link.read(in).equals("STATE 13 3 1"));
                send(s,"ANSWER 13");check(Link.read(in).equals("NO STALE"));Link.read(in);check(sim.count==4);
                System.out.println(addr+" "+s.getSession().getProtocol()+" passed "+checks+" checks, simulated phone, no real calls.");
            }
        }
    }
}
