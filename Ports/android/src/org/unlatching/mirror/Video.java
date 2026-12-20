package org.unlatching.mirror;

import android.annotation.SuppressLint;
import android.content.Context;
import android.content.res.AssetFileDescriptor;
import android.graphics.ImageFormat;
import android.hardware.camera2.*;
import android.hardware.camera2.params.StreamConfigurationMap;
import android.media.Image;
import android.media.ImageReader;
import android.os.Handler;
import android.os.HandlerThread;
import android.util.Log;
import android.util.Size;
import org.tensorflow.lite.Interpreter;

import java.io.FileInputStream;
import java.io.IOException;
import java.nio.*;
import java.nio.channels.FileChannel;
import java.util.Collections;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.atomic.AtomicReference;

/** Camera, inference and release execute on a single worker. The GL thread
 * takes a frame with its own landmarks. No camera or pose data is persisted. */
public final class Video {
    interface Listener {void ready(Video video); void failed(Video video);}
    private static final int N=Geometry.N;
    private final Context context;
    private final HandlerThread worker=new HandlerThread("MirrorCamera");
    private final Handler handler;
    private final Listener listener;
    private final int displayRotation;
    private final ByteBuffer input=ByteBuffer.allocateDirect(N*N*3).order(ByteOrder.nativeOrder());
    final Fit fit=new Fit();
    private final ArrayBlockingQueue<Frame> available=new ArrayBlockingQueue<>(2);
    private final AtomicReference<Frame> pending=new AtomicReference<>();
    private volatile boolean closed;
    private CameraDevice device;
    private CameraCaptureSession session;
    private ImageReader reader;
    private Interpreter interpreter;
    private int[] lookup;
    private Geometry geometry;
    private boolean started,opening;
    Video(Context context,int displayRotation,Listener listener){
        this.context=context.getApplicationContext();
        this.displayRotation=displayRotation;this.listener=listener;
        worker.start();handler=new Handler(worker.getLooper());
    }
    void start(){handler.post(this::open);}
    Frame take(){return pending.getAndSet(null);}
    void release(Frame f){available.offer(f);}
    void close(){
        closed=true;
        handler.post(()->{
            if(session!=null)session.close();
            if(device!=null)device.close();
            if(reader!=null)reader.close();
            if(interpreter!=null)interpreter.close();
            pending.set(null);
            // Camera2 may deliver onOpened after the activity was paused.
            // Leave the callback queue alive until it returns the device.
            if(!opening)worker.quitSafely();
        });
    }
    private void fail(Throwable cause){
        if(!closed){
            Log.w("Mirror","Capture unavailable",cause);
            listener.failed(this);
        }
    }

    static final class Frame {
        final Geometry g;
        final ByteBuffer y,u,v;
        final float[][][][] points=new float[1][1][17][3];
        long time;
        Frame(Geometry g){
            this.g=g;
            int size=g.w*g.h;
            y=ByteBuffer.allocateDirect(size);
            u=ByteBuffer.allocateDirect(size/4);
            v=ByteBuffer.allocateDirect(size/4);
        }
        private static void plane(Image.Plane src,ByteBuffer dst,int width,int height) {
            ByteBuffer input=src.getBuffer().duplicate();
            int base=input.position(),step=src.getPixelStride(),row=src.getRowStride();
            dst.clear();
            for(int j=0;j<height;j++){
                int offset=base+j*row;
                if(step==1){
                    input.limit(offset+width).position(offset);
                    dst.put(input);
                } else for(int i=0;i<width;i++)dst.put(input.get(offset+i*step));
            }
            dst.flip();
        }
        void load(Image image) {
            Image.Plane[] planes=image.getPlanes();
            plane(planes[0],y,g.w,g.h);
            plane(planes[1],u,g.w/2,g.h/2);
            plane(planes[2],v,g.w/2,g.h/2);
            time=image.getTimestamp()/1000000;
        }
        private static byte rgb(int value){return (byte)Math.min(255,Math.max(0,value>>8));}
        void tensor(int[] lookup,ByteBuffer dst) {
            dst.clear();
            for(int at:lookup){
                if(at<0){dst.put((byte)0).put((byte)0).put((byte)0);continue;}
                int i=(at/g.w/2)*(g.w/2)+(at%g.w/2);
                int luminance=((y.get(at)&255)-16)*298+128;
                int blue=(u.get(i)&255)-128,red=(v.get(i)&255)-128;
                dst.put(rgb(luminance+409*red));
                dst.put(rgb(luminance-100*blue-208*red));
                dst.put(rgb(luminance+516*blue));
            }
            dst.flip();
        }
    }

    private Interpreter loadModel() throws IOException {
        try(AssetFileDescriptor fd=context.getAssets().openFd("movenet.tflite");
            FileInputStream stream=new FileInputStream(fd.getFileDescriptor())){
            MappedByteBuffer file=stream.getChannel().map(FileChannel.MapMode.READ_ONLY,fd.getStartOffset(),fd.getLength());
            Interpreter.Options options=new Interpreter.Options();
            options.setNumThreads(2);
            return new Interpreter(file,options);
        }
    }

    @SuppressLint("MissingPermission") // Activity requests CAMERA after an explicit tap.
    private void open() {
        if(closed)return;
        try {
            CameraManager manager=context.getSystemService(CameraManager.class);
            String id=null;boolean front=false;
            for(String key:manager.getCameraIdList()){
                Integer which=manager.getCameraCharacteristics(key).get(CameraCharacteristics.LENS_FACING);
                if(which!=null && which==CameraCharacteristics.LENS_FACING_FRONT){id=key;front=true;break;}
                if(id==null)id=key;
            }
            if(id==null)throw new IOException("No camera");
            CameraCharacteristics meta=manager.getCameraCharacteristics(id);
            StreamConfigurationMap map=meta.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP);
            Size choice=null;
            float best=Float.MAX_VALUE;
            for(Size size:map.getOutputSizes(ImageFormat.YUV_420_888)){
                if((size.getWidth()|size.getHeight())%2!=0)continue;
                float cost=Math.abs(size.getWidth()-640)+Math.abs(size.getHeight()-480);
                if(cost<best){choice=size;best=cost;}
            }
            if(choice==null)throw new IOException("No YUV output");
            int rotation=(meta.get(CameraCharacteristics.SENSOR_ORIENTATION)+(front?displayRotation:-displayRotation)+360)%360;
            geometry=new Geometry(choice.getWidth(),choice.getHeight(),rotation,front);
            lookup=new int[N*N];
            for(int i=0;i<lookup.length;i++)lookup[i]=geometry.tensorPixel(i%N,i/N);
            available.add(new Frame(geometry));available.add(new Frame(geometry));
            interpreter=loadModel();
            if(closed)return;
            reader=ImageReader.newInstance(geometry.w,geometry.h,ImageFormat.YUV_420_888,3);
            reader.setOnImageAvailableListener(this::frame,handler);
            manager.openCamera(id,new CameraDevice.StateCallback(){
                public void onOpened(CameraDevice d){
                    opening=false;
                    if(closed){d.close();worker.quitSafely();return;}
                    device=d;
                    try{
                        d.createCaptureSession(Collections.singletonList(reader.getSurface()),
                            new CameraCaptureSession.StateCallback(){
                                public void onConfigured(CameraCaptureSession s){
                                    if(closed){s.close();return;}
                                    session=s;
                                    try{
                                        CaptureRequest.Builder b=d.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW);
                                        b.addTarget(reader.getSurface());
                                        s.setRepeatingRequest(b.build(),null,handler);
                                    }catch(Exception e){fail(e);}
                                }
                                public void onConfigureFailed(CameraCaptureSession s){s.close();fail(null);}
                            },handler);
                    }catch(Exception e){fail(e);}
                }
                public void onDisconnected(CameraDevice d){disconnected(d);}
                public void onError(CameraDevice d,int code){disconnected(d);}
            },handler);
            opening=true;
        }catch(Exception | LinkageError e){fail(e);}
    }
    private void disconnected(CameraDevice d){
        opening=false;
        d.close();
        if(closed)worker.quitSafely();else fail(null);
    }
    private void frame(ImageReader stream) {
        if(closed)return;
        try{
            Frame f;
            try(Image image=stream.acquireLatestImage()){
                if(image==null || (f=available.poll())==null)return;
                f.load(image);
            }
            f.tensor(lookup,input);
            interpreter.run(input,f.points);
            Frame old=pending.getAndSet(f);
            if(old!=null)release(old);
            if(!started && !closed){started=true;listener.ready(this);}
        }catch(Exception | LinkageError e){fail(e);}
    }
}
