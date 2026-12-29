package local.calldock.link;
import android.app.*;
import android.content.*;
import android.net.*;
import android.os.*;
import android.telecom.TelecomManager;
import android.telephony.*;
import android.Manifest;

public final class CallService extends Service implements Link.Phone {
    static volatile String status="Stopped";
    static volatile boolean running;
    static final String PREF="pair21";
    private volatile Link live;
    private volatile boolean closing;
    private TelephonyManager tel;
    private TelecomManager calls;
    private PhoneStateListener listener;
    private ConnectivityManager.NetworkCallback networks;
    private Notification notice(String message){
        PendingIntent home=PendingIntent.getActivity(this,1,new Intent(this,Home.class),PendingIntent.FLAG_IMMUTABLE);
        PendingIntent stop=PendingIntent.getService(this,2,new Intent(this,CallService.class).setAction("STOP"),PendingIntent.FLAG_IMMUTABLE);
        return new Notification.Builder(this,"link")
            .setContentTitle("CallDock  ·  "+message).setContentText("Call controls enabled. Audio stays on this phone.")
            .setSmallIcon(android.R.drawable.sym_action_call).setContentIntent(home)
            .addAction(new Notification.Action.Builder(android.R.drawable.ic_menu_close_clear_cancel,"Stop",stop).build())
            .setOngoing(true).setOnlyAlertOnce(true).build();
    }
    public IBinder onBind(Intent i){return null;}
    public int current(){try{return tel.getCallState();}catch(Exception e){return -1;}}
    public boolean outbound(){
        return getSharedPreferences(PREF,0).getBoolean("dial",false) && checkSelfPermission(Manifest.permission.CALL_PHONE)==0;
    }
    public boolean perform(String op,String number){
        if(closing)return false;
        int s=current();
        if(op.equals("ANSWER") && s==1){calls.acceptRingingCall();return true;}
        if((op.equals("DECLINE") && s==1)||(op.equals("END") && s==2))return calls.endCall();
        if(op.equals("DIAL") && s==0 && !calls.isInCall() && outbound() && Link.dialable(number)){
            if(Build.VERSION.SDK_INT>=29 && tel.isEmergencyNumber(number))return false;
            calls.placeCall(Uri.fromParts("tel",number,null),new Bundle());return true;
        }
        return false;
    }
    private void update(String message){
        new Handler(getMainLooper()).post(()->{
            if(closing)return;
            status=message;Home.refresh();
            getSystemService(NotificationManager.class).notify(17,notice(message));
        });
    }
    public void connected(boolean yes){update(yes?"Mac connected":"Waiting for Mac");}
    public int onStartCommand(Intent intent,int flags,int id){
        if(intent!=null && "STOP".equals(intent.getAction())){stopSelf();return START_NOT_STICKY;}
        if(running){Link l=live;if(l!=null)l.event(current());return START_STICKY;}
        String hash=getSharedPreferences(PREF,0).getString("hash","");
        if(hash.length()!=64){stopSelf();return START_NOT_STICKY;}
        NotificationChannel ch=new NotificationChannel("link","Call controls",NotificationManager.IMPORTANCE_LOW);
        getSystemService(NotificationManager.class).createNotificationChannel(ch);
        running=true;status="Starting";
        startForeground(17,notice(status));Home.refresh();
        tel=getSystemService(TelephonyManager.class);
        calls=getSystemService(TelecomManager.class);
        listener=new PhoneStateListener(){
            public void onCallStateChanged(int state,String ignored){
                Link l=live;int now=current();
                if(l!=null)l.event(state==1||now<0?state:now);
            }
        };
        try{tel.listen(listener,PhoneStateListener.LISTEN_CALL_STATE);}
        catch(Exception ex){status="Check phone permissions";stopSelf();return START_NOT_STICKY;}
        networks=new ConnectivityManager.NetworkCallback(){
            public void onLinkPropertiesChanged(Network net,LinkProperties props){
                Link l=live;if(l!=null)l.addresses(Identity.addresses());
            }
        };
        try{getSystemService(ConnectivityManager.class).registerDefaultNetworkCallback(networks);}
        catch(RuntimeException ignored){networks=null;}
        new Thread(()->{
            try(Link l=new Link(Identity.context(),Link.PORT,hash,this)){
                if(closing)return;
                live=l; if(closing)return;
                l.addresses(Identity.addresses());l.event(current());connected(false);l.serve();
            }catch(Exception e){if(!closing){status="Could not start link";stopSelf();}}
        },"CallDock listener").start();
        return START_STICKY;
    }
    public void onDestroy(){
        closing=true;running=false;
        if(networks!=null)try{getSystemService(ConnectivityManager.class).unregisterNetworkCallback(networks);}catch(Exception ignored){}
        if(listener!=null)try{tel.listen(listener,PhoneStateListener.LISTEN_NONE);}catch(Exception ignored){}
        Link l=live;live=null;
        if(l!=null)new Thread(l::close).start();
        if(!status.startsWith("Could not")&&!status.startsWith("Check"))status="Stopped";
        stopForeground(true);Home.refresh();super.onDestroy();
    }
}
