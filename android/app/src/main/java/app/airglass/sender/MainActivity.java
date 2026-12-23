package app.airglass.sender;

import android.app.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.graphics.*;
import android.graphics.drawable.*;
import android.media.projection.*;
import android.os.*;
import android.text.*;
import android.text.method.DigitsKeyListener;
import android.view.*;
import android.widget.*;

public final class MainActivity extends Activity {
    private static final int BLUE=0xff1564e8, INK=0xff121c30, MUTED=0xff50617b, GREEN=0xff067453;
    private EditText host;
    private TextView network,title,description,privacy;
    private Button start,low,high;
    private LinearLayout root;
    private boolean hd;
    private final Handler handler=new Handler(Looper.getMainLooper());
    private SharedPreferences prefs;
    private int dp(int n){return Math.round(n*getResources().getDisplayMetrics().density);}
    private GradientDrawable shape(int color,int radius){
        GradientDrawable s=new GradientDrawable(); s.setColor(color); s.setCornerRadius(dp(radius)); return s;
    }
    private void add(View v,int top,int height){
        LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-1,height==-2?-2:dp(height));
        p.topMargin=dp(top); root.addView(v,p);
    }
    private TextView text(String value,int size,int color,boolean bold,int top) {
        TextView v=new TextView(this);v.setText(value);v.setTextSize(size);v.setTextColor(color);
        if(bold)v.setTypeface(Typeface.create("sans-serif-medium",Typeface.NORMAL));
        v.setLineSpacing(dp(3),1f);add(v,top,-2);return v;
    }
    private Button button(String caption) {
        Button b=new Button(this); b.setText(caption); b.setTextSize(15); b.setAllCaps(false);
        b.setTypeface(Typeface.create("sans-serif-medium",Typeface.NORMAL)); b.setElevation(0);
        b.setStateListAnimator(null);return b;
    }
    private void quality(boolean value){
        hd=value; prefs.edit().putBoolean("hd",hd).apply();
        for(Button b:new Button[]{low,high}) {
            boolean selected=(b==high)==hd;
            b.setSelected(selected);
            b.setTextColor(selected?BLUE:MUTED);
            b.setBackground(shape(selected?Color.WHITE:Color.TRANSPARENT,11));
        }
    }
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        prefs=getSharedPreferences("airglass",MODE_PRIVATE);
        ScrollView scroll=new ScrollView(this);
        scroll.setOnApplyWindowInsetsListener((v,i)->{
            Insets a=i.getInsets(WindowInsets.Type.systemBars()|WindowInsets.Type.displayCutout()|WindowInsets.Type.ime());
            v.setPadding(a.left,a.top,a.right,a.bottom);return i;
        });
        root=new LinearLayout(this);root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(dp(23),dp(20),dp(23),dp(24));scroll.addView(root);setContentView(scroll);
        TextView brand=text("Airglass",21,INK,true,0);
        Drawable icon=getDrawable(R.drawable.brand); icon.setBounds(0,0,dp(36),dp(36));
        brand.setCompoundDrawables(icon,null,null,null);brand.setCompoundDrawablePadding(dp(10));brand.setGravity(Gravity.CENTER_VERTICAL);
        title=text("Share your screen",30,INK,true,28);
        description=text("",15,MUTED,false,7);
        text("Mac’s Tailscale IP",15,INK,true,24);
        host=new EditText(this);host.setHint("100.x.x.x");host.setText(prefs.getString("ip",getString(R.string.default_mac)));
        host.setSingleLine();host.setTextColor(INK);host.setTextSize(19);host.setTypeface(Typeface.MONOSPACE);
        host.setKeyListener(DigitsKeyListener.getInstance("0123456789."));host.setHintTextColor(0xff8a98ad);host.setPadding(dp(16),0,dp(12),0);
        GradientDrawable field=shape(Color.WHITE,14);field.setStroke(dp(1),0xffd7dfed);host.setBackground(field);add(host,8,56);
        network=text("",14,MUTED,true,9);
        text("Stream quality",15,INK,true,22);
        LinearLayout options=new LinearLayout(this);options.setPadding(dp(4),dp(4),dp(4),dp(4));options.setBackground(shape(0xffe6ecf6,14));
        low=button("720p  ·  2 Mbps"); high=button("1080p  ·  4 Mbps");
        for(Button b:new Button[]{low,high}) {
            b.setOnClickListener(v->quality(b==high));
            options.addView(b,new LinearLayout.LayoutParams(0,-1,1));
        }
        add(options,8,52);quality(prefs.getBoolean("hd",true));
        text("Up to 30 fps   ·   Video only   ·   No time limit",13,MUTED,false,10);
        start=button("");start.setTextColor(Color.WHITE);start.setTextSize(17);add(start,27,56);
        start.setOnClickListener(v->{
            if(ShareService.running) {startService(new Intent(this,ShareService.class).setAction(ShareService.STOP));return;}
            if(!ShareService.valid(ip())) {host.setError("Use the 100.x address shown in Airglass on your Mac.");return;}
            if(ShareService.tunnel(this,ip())==null) {Toast.makeText(this,"Connect Tailscale on this phone first.",Toast.LENGTH_LONG).show();return;}
            prefs.edit().putString("ip",ip()).apply();
            if(Build.VERSION.SDK_INT>=33 && checkSelfPermission("android.permission.POST_NOTIFICATIONS")!=PackageManager.PERMISSION_GRANTED && !prefs.getBoolean("asked",false)) {
                prefs.edit().putBoolean("asked",true).apply();
                requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"},11);
            } else requestCapture();
        });
        privacy=text("",14,MUTED,false,16);
        root.setFocusableInTouchMode(true);root.requestFocus();
    }
    private String ip(){return host.getText().toString().trim();}
    private void requestCapture(){
        startActivityForResult(getSystemService(MediaProjectionManager.class).createScreenCaptureIntent(),22);
    }
    @Override public void onRequestPermissionsResult(int code,String[] permissions,int[] result) {
        super.onRequestPermissionsResult(code,permissions,result);
        if(code==11) requestCapture();
    }
    @Override protected void onActivityResult(int request,int result,Intent data) {
        super.onActivityResult(request,result,data);
        if(request==22 && result==RESULT_OK && data!=null) {
            Intent i=new Intent(this,ShareService.class).putExtra("ip",ip()).putExtra("hd",hd).putExtra("grant",data);
            startForegroundService(i);
        }
    }
    private final Runnable update=new Runnable(){
        public void run(){
            boolean live=ShareService.running;
            long s=(SystemClock.elapsedRealtime()-ShareService.started)/1000;
            title.setText(live?"Sharing session":"Share your screen");
            description.setText(live?"Your Mac records the shared view. Keep this phone unlocked and Tailscale connected.":"Start the receiver in Airglass on your Mac, then enter the address it shows.");
            for(View v:new View[]{host,low,high}) v.setEnabled(!live);
            boolean valid=ShareService.valid(ip());
            boolean vpn=valid && ShareService.tunnel(MainActivity.this,ip())!=null;
            String status=live?ShareService.status+"  ·  "+String.format(java.util.Locale.US,"%02d:%02d",s/60,s%60):
                !valid?"Use your Mac’s 100.x address":vpn?"VPN route available":"Connect Tailscale on this phone";
            network.setText(status);network.setTextColor(vpn?GREEN:MUTED);
            start.setText(live?"Stop sharing":"Start sharing");
            start.setBackground(shape(live?0xffc62a3d:BLUE,15));
            privacy.setText(live?"If the connection drops, Airglass will retry until you stop sharing. Your Mac saves the next part as a new clip.":
                ShareService.status.startsWith("Couldn") || ShareService.status.startsWith("Capture")?ShareService.status:
                "Choose one app for privacy, or share your whole screen to switch apps. Screen locking ends capture.");
            handler.postDelayed(this,1000);
        }
    };
    @Override protected void onResume(){super.onResume();update.run();}
    @Override protected void onPause(){handler.removeCallbacks(update);super.onPause();}
}
