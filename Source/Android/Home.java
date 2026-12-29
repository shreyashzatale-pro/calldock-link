package local.calldock.link;

import android.Manifest;
import android.app.*;
import android.content.*;
import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.net.LocalServerSocket;
import android.net.LocalSocket;
import android.os.*;
import android.view.*;
import android.widget.*;
import java.io.*;
import java.lang.ref.WeakReference;
import java.nio.charset.StandardCharsets;

public final class Home extends Activity {
    static WeakReference<Home> active=new WeakReference<>(null);
    static void refresh(){Home h=active.get();if(h!=null)h.runOnUiThread(h::draw);}
    private SharedPreferences settings;
    private LinearLayout root;
    private TextView state,detail,ip;
    private Button primary,forget;
    private Switch allow;
    private String nonce="",msg="";
    private volatile LocalServerSocket server;
    private volatile boolean waiting;
    private boolean foreground,changing;
    private int dp(int n){return Math.round(n*getResources().getDisplayMetrics().density);}
    private TextView text(String s,int size,int color,boolean bold){
        TextView v=new TextView(this);v.setText(s);v.setTextSize(size);v.setTextColor(color);
        if(bold)v.setTypeface(Typeface.DEFAULT_BOLD);v.setPadding(0,dp(7),0,dp(7));root.addView(v);return v;
    }
    private Button button(String s,int bg,int fg){
        Button b=new Button(this);b.setText(s);b.setTextColor(fg);b.setTextSize(16);b.setAllCaps(false);
        GradientDrawable d=new GradientDrawable();d.setColor(bg);d.setCornerRadius(dp(20));b.setBackground(d);
        LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-1,dp(56));p.setMargins(0,dp(12),0,dp(8));root.addView(b,p);
        return b;
    }
    public void onCreate(Bundle b){
        super.onCreate(b);settings=getSharedPreferences(CallService.PREF,0);
        getWindow().setStatusBarColor(0xff091724);getWindow().setNavigationBarColor(0xff091724);
        ScrollView sc=new ScrollView(this);sc.setBackgroundColor(0xff091724);
        root=new LinearLayout(this);root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(dp(24),dp(32),dp(24),dp(36));sc.addView(root);setContentView(sc);
        text("CALLDOCK    /    LINK",13,0xff65edc6,true).setLetterSpacing(.12f);
        state=text("",31,Color.WHITE,true);detail=text("",16,0xffc0cfdc,false);
        primary=button("",0xff6ef0c6,0xff092220);
        primary.setOnClickListener(v->{
            if(waiting){cancel();draw();return;}
            if(CallService.running){stopService(new Intent(this,CallService.class));return;}
            if(!permissions()){
                requestPermissions(new String[]{Manifest.permission.READ_PHONE_STATE,Manifest.permission.ANSWER_PHONE_CALLS},1);
            } else proceed();
        });
        allow=new Switch(this);allow.setText("Allow outgoing mobile calls");allow.setTextColor(Color.WHITE);allow.setTextSize(15);
        allow.setPadding(0,dp(14),0,dp(14));root.addView(allow);
        allow.setOnCheckedChangeListener((v,on)->{
            if(changing)return;
            if(on && checkSelfPermission(Manifest.permission.CALL_PHONE)!=0)
                requestPermissions(new String[]{Manifest.permission.CALL_PHONE},2);
            else changeDial(on);
        });
        text("Voice stays on this phone or its headset. Answering from the Mac can open this phone’s microphone. Carrier charges may apply to outgoing calls.",14,0xff9eb2c2,false);
        text("PHONE ADDRESSES",12,0xff6ef0c6,true).setLetterSpacing(.09f);
        ip=text("",14,0xffd1e2ec,false);ip.setTextIsSelectable(true);ip.setOnClickListener(v->draw());
        forget=button("Unlink Mac",0xff193143,0xffffb2ad);
        forget.setOnClickListener(v->new AlertDialog.Builder(this).setTitle("Unlink this Mac?")
            .setMessage("Stops the connection. A new USB pairing will be needed.")
            .setNegativeButton("Cancel",null).setPositiveButton("Unlink",(a,w)->{
                stopService(new Intent(this,CallService.class));settings.edit().clear().commit();msg="";draw();
            }).show());
        onNewIntent(getIntent());
    }
    protected void onNewIntent(Intent i){
        super.onNewIntent(i);setIntent(i);
        String n=i.getStringExtra("setup"); if(n!=null&&n.matches("[a-f0-9]{24}"))nonce=n;
        if(foreground)draw();
    }
    protected void onResume(){super.onResume();active=new WeakReference<>(this);foreground=true;draw();}
    protected void onStop(){super.onStop();foreground=false;active.clear();cancel();}
    private boolean permissions(){
        return checkSelfPermission(Manifest.permission.READ_PHONE_STATE)==0 &&
            checkSelfPermission(Manifest.permission.ANSWER_PHONE_CALLS)==0;
    }
    private void changeDial(boolean on){
        settings.edit().putBoolean("dial",on).apply();
        if(CallService.running)startService(new Intent(this,CallService.class));
        draw();
    }
    public void onRequestPermissionsResult(int code,String[] p,int[] result){
        super.onRequestPermissionsResult(code,p,result);
        if(code==2){changeDial(checkSelfPermission(Manifest.permission.CALL_PHONE)==0);return;}
        if(permissions())proceed();else{msg="Phone access is needed for call controls.";draw();}
    }
    private void startLink(){
        msg="";
        try{startForegroundService(new Intent(this,CallService.class));}
        catch(RuntimeException e){msg="Open CallDock Link and tap Start link.";draw();}
    }
    private void cancel(){
        waiting=false;LocalServerSocket s=server;
        if(s!=null)try{s.close();}catch(Exception ignored){}
    }
    private void proceed(){
        if(settings.contains("hash")){startLink();return;}
        if(nonce.isEmpty())return;
        final String id=nonce;
        waiting=true;msg="";draw();
        new Handler(getMainLooper()).postDelayed(()->{
            if(waiting && id.equals(nonce)){cancel();msg="Pairing expired. Run the installer again.";draw();}
        },90000);
        new Thread(()->{
            try{
                String token=Link.random(),pin=Identity.pin(),hash=Link.authHash(token);
                LocalServerSocket ls=new LocalServerSocket("calldock_"+id);
                server=ls;
                try{
                    while(waiting){
                        try(LocalSocket c=ls.accept()){
                            int uid=c.getPeerCredentials().getUid();
                            if(uid!=2000 && uid!=0)continue;
                            c.setSoTimeout(3000);
                            if(!Link.read(c.getInputStream()).equals("GET "+id)||!waiting)continue;
                            String info="CD2 "+token+" "+pin+" "+Identity.addresses()+"\n";
                            c.getOutputStream().write(info.getBytes(StandardCharsets.US_ASCII));
                            c.getOutputStream().flush();
                            if(!waiting)break;
                            if(!settings.edit().putString("hash",hash).commit())throw new IOException();
                            waiting=false;runOnUiThread(()->{nonce="";startLink();draw();});break;
                        }
                    }
                }finally{ls.close();server=null;}
            }catch(Exception e){if(waiting){waiting=false;runOnUiThread(()->{msg="Could not pair. Reconnect USB and retry.";draw();});}}
        },"USB pairing").start();
    }
    private void draw(){
        boolean paired=settings.contains("hash");
        String title=waiting?"Pairing by USB":paired?CallService.status:nonce.isEmpty()?"Connect your Mac":"Link this Mac?";
        if(!title.contentEquals(state.getText())){
            state.setAlpha(0.3f);state.setTranslationY(dp(6));state.setText(title);
            state.animate().alpha(1).translationY(0).setDuration(260).start();
        }
        detail.setText(!msg.isEmpty()?msg:waiting?"Keep the cable connected and this screen open.":
            paired?CallService.running?"Your paired Mac can control SIM calls. Stop here at any time.":"Start to accept encrypted connections from your Mac.":
            nonce.isEmpty()?"Connect this phone with a USB data cable and run the Mac installer.":
            "Match "+nonce.substring(0,8)+" with Terminal on your own Mac. Linking allows that Mac to answer, decline and end calls.");
        primary.setText(waiting?"Cancel":CallService.running?"Stop link":paired?"Start link":"Link & start");
        primary.setEnabled(paired || !nonce.isEmpty());primary.setAlpha(primary.isEnabled()?1f:.45f);
        changing=true;allow.setChecked(settings.getBoolean("dial",false) && checkSelfPermission(Manifest.permission.CALL_PHONE)==0);changing=false;
        allow.setEnabled(paired&&!waiting);forget.setVisibility(paired?View.VISIBLE:View.GONE);
        String a=Identity.addresses();ip.setText(a.isEmpty()?"USB only • tap to refresh":a.replace(" ","\n"));
    }
}
