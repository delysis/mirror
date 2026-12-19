package org.unlatching.mirror;

import android.Manifest;
import android.app.*;
import android.content.pm.PackageManager;
import android.content.res.AssetFileDescriptor;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.media.*;
import android.opengl.GLSurfaceView;
import android.os.*;
import android.util.Log;
import android.view.*;
import android.widget.*;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import static android.view.ViewGroup.LayoutParams.*;

public final class MirrorActivity extends Activity implements Video.Listener {
    private static final int INK=0xff091317, PAPER=0xfff3ebd5, AQUA=0xff79e2ce,
        MUTED=0xffa5b7af, GOLD=0xffffcc6e, CORAL=0xffff8061;
    private static final int CAMERA_REQUEST=8;
    private GLSurfaceView surface;
    private Atlas atlas;
    private ProgressBar busy;
    private LinearLayout root,plates;
    private HorizontalScrollView modes;
    private TextView camera,practice,caption,play,chapterName;
    private LinearLayout controls;
    private final ArrayList<String[]> cues=new ArrayList<>();
    private int current=-1;
    private final Handler clock=new Handler(Looper.getMainLooper());
    private MediaPlayer player;
    private boolean resumed,wantsCamera,paused,loaded;
    private long remaining,deadline,duration;
    private int dp(int x){return Math.round(x*getResources().getDisplayMetrics().density);}
    private LinearLayout row(){
        LinearLayout box=new LinearLayout(this);
        box.setGravity(Gravity.CENTER_VERTICAL);
        box.setPadding(dp(4),dp(3),dp(4),dp(3));return box;
    }
    private void color(TextView v,int foreground,int fill){
        GradientDrawable d=new GradientDrawable();
        d.setColor(fill);d.setCornerRadius(dp(11));
        v.setBackground(d);v.setTextColor(foreground);
    }
    private TextView button(LinearLayout bar,String text,String description,View.OnClickListener action){
        TextView v=new TextView(this);
        v.setText(text);v.setTextSize(15);v.setSingleLine(true);v.setGravity(Gravity.CENTER);
        v.setTypeface(Typeface.create("sans-serif-medium",Typeface.NORMAL));
        v.setMinWidth(dp(46));v.setPadding(dp(10),0,dp(10),0);
        v.setFocusable(true);v.setClickable(true);
        v.setContentDescription(description);v.setTooltipText(description);
        v.setOnClickListener(action);
        v.setOnFocusChangeListener((button,focused)->button.setAlpha(focused?.72f:1f));
        color(v,PAPER,0);
        bar.addView(v,new LinearLayout.LayoutParams(WRAP_CONTENT,dp(46)));
        return v;
    }
    private void spring(LinearLayout bar){bar.addView(new Space(this),new LinearLayout.LayoutParams(0,1,1));}
    private String textFile(String path){
        try(BufferedReader r=new BufferedReader(new InputStreamReader(getAssets().open(path),StandardCharsets.UTF_8))){
            StringBuilder result=new StringBuilder();
            for(String s;(s=r.readLine())!=null;)result.append(s).append('\n');
            return result.toString();
        } catch(IOException e){throw new IllegalStateException(e);}
    }

    @Override protected void onCreate(Bundle state){
        super.onCreate(state);
        if(Build.VERSION.SDK_INT>=30)getWindow().setDecorFitsSystemWindows(false);
        root=new LinearLayout(this);root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(INK);
        if(Build.VERSION.SDK_INT>=30)root.setOnApplyWindowInsetsListener((view,insets)->{
            android.graphics.Insets safe=insets.getInsets(WindowInsets.Type.systemBars()|WindowInsets.Type.displayCutout());
            view.setPadding(safe.left,safe.top,safe.right,safe.bottom);return insets;
        });
        String[] lines=textFile("practice.tsv").split("\n");
        for(String line:lines)cues.add(line.split("\t"));
        LinearLayout top=row();
        button(top,"ⓘ","About Mirror",v->about()).setTextSize(21);
        button(top,"↺","Reset framing",v->{atlas.reset();surface.requestRender();}).setTextSize(24);
        spring(top);
        practice=button(top,"Practice","Choose a guided practice",v->chooseChapter());
        spring(top);
        camera=button(top,"Start","Start camera",v->toggleCamera());
        color(camera,INK,AQUA);camera.setEnabled(false);camera.setAlpha(.5f);
        root.addView(top,MATCH_PARENT,WRAP_CONTENT);

        FrameLayout stage=new FrameLayout(this);
        busy=new ProgressBar(this);
        surface=new GLSurfaceView(this);
        surface.setEGLContextClientVersion(3);
        surface.setEGLConfigChooser(8,8,8,8,24,0);
        surface.setPreserveEGLContextOnPause(true);
        atlas=new Atlas(getAssets(),()->runOnUiThread(()->{
            loaded=true;camera.setEnabled(true);camera.setAlpha(1f);
            busy.setVisibility(View.GONE);
        }));
        surface.setRenderer(atlas);
        surface.setRenderMode(GLSurfaceView.RENDERMODE_WHEN_DIRTY);
        gestures();
        stage.addView(surface,MATCH_PARENT,MATCH_PARENT);
        stage.addView(busy,new FrameLayout.LayoutParams(dp(40),dp(40),Gravity.CENTER));
        root.addView(stage,new LinearLayout.LayoutParams(MATCH_PARENT,0,1f));

        caption=new TextView(this);
        caption.setGravity(Gravity.CENTER);
        caption.setTypeface(Typeface.SERIF);caption.setTextColor(PAPER);caption.setTextSize(17);
        caption.setPadding(dp(14),dp(6),dp(14),dp(6));caption.setVisibility(View.GONE);
        root.addView(caption,MATCH_PARENT,WRAP_CONTENT);
        controls=row();controls.setVisibility(View.GONE);
        chapterName=button(controls,"","Practice chapter",v->chooseChapter());
        color(chapterName,GOLD,0);
        spring(controls);
        button(controls,"‹","Previous cue",v->move(-1)).setTextSize(25);
        play=button(controls,"Ⅱ","Pause narration",v->pause(!paused));
        color(play,AQUA,0xff173231);
        button(controls,"›","Next cue",v->move(1)).setTextSize(25);
        button(controls,"×","Close practice",v->endPractice()).setTextSize(23);
        root.addView(controls,MATCH_PARENT,WRAP_CONTENT);
        modes=new HorizontalScrollView(this);modes.setHorizontalScrollBarEnabled(false);
        plates=row();
        for(int i=0;i<Atlas.MODES.length;i++){
            final int mode=i;
            button(plates,Atlas.MODES[i],Atlas.MODES[i],v->select(mode));
        }
        modes.addView(plates);root.addView(modes,MATCH_PARENT,WRAP_CONTENT);
        LinearLayout glass=row();
        TextView label=button(glass,"◐","Toggle glass opacity",v->{});
        label.setTextSize(21);color(label,AQUA,0);
        SeekBar opacity=new SeekBar(this);
        opacity.setMax(100);opacity.setProgress(84);opacity.setContentDescription("Anatomy opacity");
        opacity.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){
            public void onProgressChanged(SeekBar s,int n,boolean user){atlas.opacity=n/100f;surface.requestRender();}
            public void onStartTrackingTouch(SeekBar s){}
            public void onStopTrackingTouch(SeekBar s){}
        });
        label.setOnClickListener(v->opacity.setProgress(opacity.getProgress()>=70?32:90));
        glass.addView(opacity,new LinearLayout.LayoutParams(0,dp(40),1));
        TextView plane=button(glass,"Scan","Toggle illuminated cross-section",v->{
            atlas.scan=!atlas.scan;color((TextView)v,atlas.scan?GOLD:MUTED,0);
            render();
        });
        plane.setId(android.R.id.button1);color(plane,MUTED,0);
        root.addView(glass,MATCH_PARENT,WRAP_CONTENT);
        setContentView(root);select(state==null?0:state.getInt("mode"));
    }

    private void about(){
        String body="Transparency Mirror  ·  Android 0.21.36\n\n"+
            "Drag to turn the atlas. Pinch to zoom, use two fingers to pan, and double tap to reset. "+
            "Start uses the front camera when available. Face it with both shoulders in view. "+
            "The overlay estimates a single frontal pose. Depth and hidden joints are approximate. "+
            "The light is animated. It does not measure your pulse. Camera images are processed only on the device.\n\n"+
            textFile("Anatomy.txt")+"\n"+textFile("Voice.txt")+
            "\nMoveNet SinglePose Lightning · Google · Apache 2.0\nhttps://www.kaggle.com/models/google/movenet\n\nLiteRT · Google\n"+textFile("LiteRT.txt");
        new AlertDialog.Builder(this).setTitle("Mirror").setMessage(body)
            .setPositiveButton(android.R.string.ok,null).show();
    }
    private void select(int index){
        atlas.mode=index;
        for(int i=0;i<plates.getChildCount();i++){
            TextView item=(TextView)plates.getChildAt(i);
            item.setSelected(i==index);
            color(item,i==index?AQUA:PAPER,i==index?0xff173231:0);
        }
        modes.post(()->{
            View item=plates.getChildAt(index);
            modes.smoothScrollTo(item.getLeft()-(modes.getWidth()-item.getWidth())/2,0);
        });
        render();
    }
    private void gestures(){
        GestureDetector tap=new GestureDetector(this,new GestureDetector.SimpleOnGestureListener(){
            public boolean onDown(MotionEvent e){return true;}
            public boolean onDoubleTap(MotionEvent e){atlas.reset();surface.requestRender();return true;}
        });
        ScaleGestureDetector scale=new ScaleGestureDetector(this,new ScaleGestureDetector.SimpleOnScaleGestureListener(){
            public boolean onScale(ScaleGestureDetector d){
                atlas.zoom=Math.max(.42f,Math.min(6,atlas.zoom*d.getScaleFactor()));return true;
            }
        });
        surface.setOnTouchListener(new View.OnTouchListener(){
            private float lastX,lastY;private int previous;
            public boolean onTouch(View v,MotionEvent e){
                tap.onTouchEvent(e);scale.onTouchEvent(e);
                int n=e.getPointerCount();float x=e.getX(),y=e.getY();
                if(n>1){x=(x+e.getX(1))/2;y=(y+e.getY(1))/2;}
                if(e.getActionMasked()==MotionEvent.ACTION_MOVE && previous==n){
                    float dx=(x-lastX)/v.getWidth(),dy=(y-lastY)/v.getHeight();
                    if(n==1 && atlas.video==null)atlas.angle-=dx*4.7f;
                    else atlas.panX=Math.max(-2,Math.min(2,atlas.panX+dx));
                    atlas.panY=Math.max(-2,Math.min(2,atlas.panY+dy));
                }
                previous=n;lastX=x;lastY=y;surface.requestRender();return true;
            }
        });
    }
    private final Runnable redraw=this::render;
    private void render(){
        if(current>=0 && duration>0){
            long left=paused?remaining:Math.max(0,deadline-SystemClock.uptimeMillis());
            atlas.progress=1-left/(float)duration;
        }
        clock.removeCallbacks(redraw);surface.requestRender();
        if(resumed && (atlas.video!=null || atlas.mode==9 || atlas.opening || atlas.scan))
            clock.postDelayed(redraw,atlas.video==null?50:33);
    }

    private void toggleCamera(){
        if(atlas.video!=null || wantsCamera){stopCamera();return;}
        wantsCamera=true;
        if(checkSelfPermission(Manifest.permission.CAMERA)!=PackageManager.PERMISSION_GRANTED){
            requestPermissions(new String[]{Manifest.permission.CAMERA},CAMERA_REQUEST);
        } else startCamera();
    }
    public void onRequestPermissionsResult(int code,String[] permissions,int[] results){
        super.onRequestPermissionsResult(code,permissions,results);
        if(code==CAMERA_REQUEST){
            if(results.length>0 && results[0]==PackageManager.PERMISSION_GRANTED)startCamera();
            else {wantsCamera=false;Toast.makeText(this,"Camera permission denied",Toast.LENGTH_SHORT).show();}
        }
    }
    private void startCamera(){
        if(!resumed || !loaded || !wantsCamera || atlas.video!=null ||
           checkSelfPermission(Manifest.permission.CAMERA)!=PackageManager.PERMISSION_GRANTED)return;
        wantsCamera=false;
        atlas.reset();busy.setVisibility(View.VISIBLE);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        camera.setText("Stop");camera.setTooltipText("Stop camera");camera.setContentDescription("Stop camera");
        color(camera,INK,CORAL);
        int displayRotation=getWindowManager().getDefaultDisplay().getRotation()*90;
        Video video=new Video(this,displayRotation,this);
        atlas.video=video;video.start();render();
    }
    private void stopCamera(){
        wantsCamera=false;
        Video current=atlas.video;
        if(current==null)return;
        atlas.video=null;current.close();busy.setVisibility(View.GONE);
        if(currentPracticeIdle())getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        camera.setText("Start");camera.setTooltipText("Start camera");camera.setContentDescription("Start camera");
        color(camera,INK,AQUA);render();
    }
    public void ready(Video source){runOnUiThread(()->{if(source==atlas.video)busy.setVisibility(View.GONE);});}
    public void failed(Video source){runOnUiThread(()->{
        if(source!=atlas.video)return;
        stopCamera();Toast.makeText(this,"Camera unavailable",Toast.LENGTH_SHORT).show();
    });}

    private void chooseChapter(){
        PopupMenu menu=new PopupMenu(this,practice);
        String last="";
        for(int i=0;i<cues.size();i++){
            String chapter=cues.get(i)[0];
            if(!chapter.equals(last))menu.getMenu().add(0,i,0,chapter);
            last=chapter;
        }
        menu.setOnMenuItemClickListener(item->{cue(item.getItemId());return true;});
        menu.show();
    }
    private final Runnable next=()->move(1);
    private void move(int delta){
        int target=current+delta;
        if(target<0 || target>=cues.size() || !cues.get(current)[0].equals(cues.get(target)[0])){
            if(delta>0)endPractice();else cue(current);
        }else cue(target);
    }
    private void pause(boolean value){
        if(paused==value || current<0)return;
        paused=value;
        if(paused){
            if(atlas.video==null)getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            clock.removeCallbacks(next);
            remaining=Math.max(0,deadline-SystemClock.uptimeMillis());
            if(player!=null && player.isPlaying())player.pause();
        }else{
            getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            if(player!=null && player.getCurrentPosition()<player.getDuration())player.start();
            deadline=SystemClock.uptimeMillis()+remaining;
            clock.postDelayed(next,remaining);
        }
        play.setText(paused?"▶":"Ⅱ");play.setContentDescription(paused?"Resume narration":"Pause narration");
        play.setTooltipText(play.getContentDescription());
    }
    private boolean currentPracticeIdle(){return current<0 || paused;}
    private void silence(){
        clock.removeCallbacks(next);
        if(player!=null){player.release();player=null;}
    }
    private void effects(boolean scan,boolean glow){
        atlas.scan=scan;atlas.opening=glow;
        color(root.findViewById(android.R.id.button1),scan?GOLD:MUTED,0);
        render();
    }
    private void cue(int index){
        silence();current=index;String[] data=cues.get(index);
        if(index==0 || !cues.get(index-1)[0].equals(data[0])){
            select(9);atlas.reset();
        }
        chapterName.setText(data[0]);chapterName.setContentDescription(data[0]+" • "+data[1]);
        caption.setText(data[2]);caption.setVisibility(View.VISIBLE);controls.setVisibility(View.VISIBLE);
        try(AssetFileDescriptor fd=getAssets().openFd("Alba/"+data[4])){
            player=new MediaPlayer();
            player.setAudioAttributes(new AudioAttributes.Builder().setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .setUsage(AudioAttributes.USAGE_MEDIA).build());
            player.setDataSource(fd.getFileDescriptor(),fd.getStartOffset(),fd.getLength());player.prepare();
        }catch(IOException | IllegalStateException e){Log.w("Mirror","Narration unavailable",e);silence();}
        duration=remaining=Long.parseLong(data[3]);paused=true;pause(false);
        atlas.stage=data[5];effects(Plane.directed(data[5]),data[0].equals("Opening"));
    }
    private void endPractice(){
        silence();current=-1;paused=false;caption.setVisibility(View.GONE);controls.setVisibility(View.GONE);
        if(atlas.video==null)getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        atlas.stage="plain";effects(false,false);
    }
    @Override protected void onSaveInstanceState(Bundle state){super.onSaveInstanceState(state);state.putInt("mode",atlas.mode);}
    @Override protected void onResume(){super.onResume();resumed=true;surface.onResume();render();startCamera();}
    @Override protected void onPause(){
        resumed=false;clock.removeCallbacks(redraw);pause(true);
        if(atlas.video!=null)stopCamera();
        surface.onPause();super.onPause();
    }
    @Override protected void onDestroy(){silence();clock.removeCallbacksAndMessages(null);super.onDestroy();}
}
