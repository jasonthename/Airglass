package app.airglass.sender;

import android.app.*;
import android.content.*;
import android.content.pm.ServiceInfo;
import android.hardware.display.*;
import android.media.*;
import android.media.projection.*;
import android.net.*;
import android.os.*;
import android.view.Surface;
import java.io.*;
import java.net.*;
import java.nio.ByteBuffer;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicBoolean;

public final class ShareService extends Service {
    static volatile String status="Ready to share";
    static volatile boolean running;
    static volatile long started;
    static final String STOP="app.airglass.sender.STOP";
    static final String CHANNEL="sharing";
    private final AtomicBoolean ending=new AtomicBoolean();
    private final Handler main=new Handler(Looper.getMainLooper());
    private volatile Socket current;
    private MediaProjection projection;
    private MediaCodec codec;
    private Surface surface;
    private VirtualDisplay display;
    private Thread worker;
    private String host;
    private volatile long writing;
    private final Avc avc=new Avc();
    private final MediaProjection.Callback callback=new MediaProjection.Callback(){
        @Override public void onStop(){finish("Screen sharing ended");}
    };

    static boolean valid(String ip) {
        String[] a=ip.split("\\.",-1);
        if(a.length!=4 || !"100".equals(a[0])) return false;
        for(int i=1;i<4;i++) {
            if(!a[i].matches("0|[1-9][0-9]{0,2}")) return false;
            int x=Integer.parseInt(a[i]);
            if(x>255 || (i==1 && (x<64 || x>127))) return false;
        }
        return true;
    }

    static Network tunnel(Context c,String ip) {
        if(!valid(ip)) return null;
        ConnectivityManager cm=c.getSystemService(ConnectivityManager.class);
        Network n=cm.getActiveNetwork();
        NetworkCapabilities caps=cm.getNetworkCapabilities(n);
        if(caps==null || !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) return null;
        LinkProperties props=cm.getLinkProperties(n);
        if(props==null) return null;
        try {
            InetAddress address=InetAddress.getByName(ip);
            for(RouteInfo route:props.getRoutes()) if(route.matches(address)) return n;
        } catch(IOException ignored) {}
        return null;
    }
    @Override public IBinder onBind(Intent i){return null;}
    private PendingIntent action(boolean stop) {
        Intent i=stop?new Intent(this,ShareService.class).setAction(STOP):new Intent(this,MainActivity.class);
        int flags=PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT;
        return stop?PendingIntent.getService(this,1,i,flags):PendingIntent.getActivity(this,2,i,flags);
    }
    private Notification notice(String text) {
        return new Notification.Builder(this,CHANNEL).setSmallIcon(android.R.drawable.ic_menu_share)
            .setContentTitle("Airglass · "+host).setContentText(text).setContentIntent(action(false))
            .setOngoing(true).setOnlyAlertOnce(true).setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            .addAction(new Notification.Action.Builder(null,"Stop sharing",action(true)).build()).build();
    }
    private void state(String text) {
        main.post(()->{
            if(ending.get() || status.equals(text)) return;
            status=text;
            getSystemService(NotificationManager.class).notify(20,notice(text));
        });
    }
    @Override public int onStartCommand(Intent i,int flags,int id) {
        if(i==null || STOP.equals(i.getAction())) { finish("Sharing stopped"); return START_NOT_STICKY; }
        if(running || ending.get()) return START_NOT_STICKY;
        host=i.getStringExtra("ip");
        if(host==null || !valid(host)) {finish("Check your Mac address");return START_NOT_STICKY;}
        try {
            running=true; started=SystemClock.elapsedRealtime(); status="Connecting to Mac…";
            getSystemService(NotificationManager.class).createNotificationChannel(new NotificationChannel(CHANNEL,"Screen sharing",NotificationManager.IMPORTANCE_LOW));
            startForeground(20,notice(status),ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION);
            Intent token=i.getParcelableExtra("grant");
            projection=getSystemService(MediaProjectionManager.class).getMediaProjection(Activity.RESULT_OK,token);
            projection.registerCallback(callback,main);
            boolean hd=i.getBooleanExtra("hd",true);
            try { prepare(hd?1920:1280,hd?1080:720,hd?4000000:2000000); }
            catch(Exception e) {
                releaseCodec();
                prepare(1280,720,2000000);
            }
            // Keep one canvas and projection across rotations. Android 12L+ scales and centers the content.
            MediaFormat format=codec.getInputFormat();
            display=projection.createVirtualDisplay("Airglass",format.getInteger(MediaFormat.KEY_WIDTH),
                format.getInteger(MediaFormat.KEY_HEIGHT),getResources().getDisplayMetrics().densityDpi,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,surface,null,main);
            if(display==null) throw new IOException("Display unavailable");
            worker=new Thread(this::run,"Airglass sender");
            worker.start();
            main.postDelayed(watchdog,500);
        } catch(Exception e) {finish("Couldn’t start capture. Try 720p and grant access again.");}
        return START_NOT_STICKY;
    }

    private void prepare(int w,int h,int rate) throws IOException {
        MediaFormat f=MediaFormat.createVideoFormat("video/avc",w,h);
        f.setInteger(MediaFormat.KEY_COLOR_FORMAT,MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface);
        f.setInteger(MediaFormat.KEY_BIT_RATE,rate);
        f.setInteger(MediaFormat.KEY_FRAME_RATE,30);
        f.setFloat(MediaFormat.KEY_MAX_FPS_TO_ENCODER,30f);
        f.setInteger(MediaFormat.KEY_I_FRAME_INTERVAL,1);
        f.setInteger(MediaFormat.KEY_MAX_B_FRAMES,0);
        f.setLong(MediaFormat.KEY_REPEAT_PREVIOUS_FRAME_AFTER,250000L);
        f.setInteger(MediaFormat.KEY_PRIORITY,0);
        codec=MediaCodec.createEncoderByType("video/avc");
        codec.configure(f,null,null,MediaCodec.CONFIGURE_FLAG_ENCODE);
        surface=codec.createInputSurface();
        codec.start();
    }
    private void keyFrame() {
        Bundle b=new Bundle(); b.putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME,0);
        codec.setParameters(b);
    }
    private static byte[] bytes(ByteBuffer b) {
        byte[] data=new byte[b.remaining()]; b.get(data); return data;
    }
    private void send(Network vpn) throws IOException {
        Socket s=new Socket();
        current=s;
        try(Socket ignored=s) {
            if(ending.get()) return;
            vpn.bindSocket(s);
            s.setSendBufferSize(65536);
            s.connect(new InetSocketAddress(host,1935),3500);
            try(Rtmp r=new Rtmp(s)) {
                writing=SystemClock.elapsedRealtime();
                try {r.open(host);} finally {writing=0;}
                long base=-1, last=-1, nextSync=0, networkCheck=0, lastSent=SystemClock.elapsedRealtime();
                MediaCodec.BufferInfo info=new MediaCodec.BufferInfo();
                // Discard frames from an outage rather than replaying a stale queue.
                for(int j=0;j<64;j++) {
                    int k=codec.dequeueOutputBuffer(info,0);
                    if(k==MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) formatChanged();
                    else if(k<0) break;
                    else codec.releaseOutputBuffer(k,false);
                }
                formatChangedIfReady();
                keyFrame();
                while(!ending.get() && !r.closed()) {
                    long now=SystemClock.elapsedRealtime();
                    if(now>=networkCheck) {
                        if(!vpn.equals(tunnel(this,host))) throw new IOException("Network changed");
                        networkCheck=now+1000;
                    }
                    if(now-lastSent>=3000) {
                        writing=now;
                        try {r.ping(); lastSent=now;} finally {writing=0;}
                    }
                    if(now>=nextSync) {keyFrame(); nextSync=now+1000;}
                    int k=codec.dequeueOutputBuffer(info,80000);
                    if(k==MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {formatChanged(); continue;}
                    if(k<0) continue;
                    byte[] unit;
                    try {
                        ByteBuffer b=codec.getOutputBuffer(k);
                        if(b==null || info.size==0) continue;
                        b.position(info.offset); b.limit(info.offset+info.size);
                        unit=avc.pack(bytes(b),(info.flags&MediaCodec.BUFFER_FLAG_KEY_FRAME)!=0);
                    } finally {codec.releaseOutputBuffer(k,false);}
                    if(unit==null) continue;
                    writing=SystemClock.elapsedRealtime();
                    try {
                        if(base<0) {
                            if(unit[0]!=0x17 || avc.sps==null || avc.pps==null) continue;
                            r.config(avc.sps,avc.pps);
                            base=info.presentationTimeUs;
                        }
                        long ts=Math.max(last+1,(info.presentationTimeUs-base)/1000);
                        r.frame(unit,ts);
                        if(last<0) state("Sharing with your Mac");
                        last=ts; lastSent=SystemClock.elapsedRealtime();
                    } finally {writing=0;}
                }
            }
        } finally {current=null;}
    }
    private void formatChangedIfReady() throws IOException {
        try {formatChanged();} catch(IllegalStateException ignored) {}
    }
    private void formatChanged() throws IOException {
        MediaFormat f=codec.getOutputFormat();
        for(String key:new String[]{"csd-0","csd-1"}) {
            ByteBuffer b=f.getByteBuffer(key); if(b!=null) avc.pack(bytes(b.duplicate()),false);
        }
    }
    private final Runnable watchdog=new Runnable(){
        public void run(){
            if(ending.get()) return;
            long since=writing;
            if(since!=0 && SystemClock.elapsedRealtime()-since>4500) disconnect();
            main.postDelayed(this,500);
        }
    };
    private void run() {
        try {
            while(!ending.get()) {
                Network n=tunnel(this,host);
                if(n==null) state("Waiting for Tailscale…");
                else {
                    try {send(n);} catch(IOException ignored) {}
                    state("Reconnecting · check the Mac receiver");
                }
                if(!ending.get()) Thread.sleep(1500);
            }
        } catch(InterruptedException ignored) {Thread.currentThread().interrupt();}
        catch(RuntimeException e) {main.post(()->finish("Capture interrupted. Start sharing again."));}
        finally {main.post(this::releaseCodec);}
    }
    private void disconnect() {
        Socket s=current;
        if(s!=null) try {s.close();} catch(IOException ignored) {}
    }
    private void releaseCodec() {
        if(codec!=null) {try {codec.release();} catch(Exception ignored){} codec=null;}
        if(surface!=null) {surface.release();surface=null;}
    }
    private void finish(String text) {
        if(!ending.compareAndSet(false,true)) return;
        status=text;
        main.removeCallbacks(watchdog);
        disconnect();
        if(worker!=null) worker.interrupt();
        if(display!=null) display.release();
        if(projection!=null) {projection.unregisterCallback(callback); projection.stop();}
        if(worker==null) releaseCodec();
        running=false;
        stopForeground(STOP_FOREGROUND_REMOVE); stopSelf();
    }
    @Override public void onDestroy(){finish("Screen sharing stopped");super.onDestroy();}
}
