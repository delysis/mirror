package org.unlatching.mirror;

import android.content.res.AssetManager;
import android.opengl.GLSurfaceView;
import android.os.SystemClock;
import java.io.*;
import java.nio.*;
import java.nio.channels.*;
import java.nio.charset.StandardCharsets;
import java.util.function.Consumer;
import org.unlatching.mirror.Geometry.Facing;
import javax.microedition.khronos.egl.EGLConfig;
import javax.microedition.khronos.opengles.GL10;
import static android.opengl.GLES30.*;

/** Native GLES 3 rendering of the same packed geometry as the Metal path. */
public final class Atlas implements GLSurfaceView.Renderer {
    static final String[] MODES={"Torso","Heart","Breath","Viscera","Back","Bones","Whole","Head","Muscle","Radiance"};
    private static final int GROUPS=175;
    private final AssetManager assets;
    private final Runnable loaded;
    private final Consumer<Facing> onFacing;
    private Facing lastFacing;
    private final int[] start=new int[GROUPS],count=new int[GROUPS];
    private final int[] textures=new int[3];
    private int body,background,lens,marker,vao,xLocation,yLocation,paintLocation;
    private boolean loadedOnce;
    private int width,height;
    private Video active;
    private Geometry frame;
    private long latest;

    volatile Video video;
    volatile FocusView focus;
    volatile float pitch;
    volatile int mode=6;
    private final float[][] bounds=new float[GROUPS][6];
    private Geometry.AtlasBounds full;
    volatile float angle,zoom=1,panX,panY;
    volatile int headerHeight,headerGap;
    volatile float opacity=0.84f;
    volatile boolean opening,scan;
    volatile String stage="plain";
    volatile float progress;
    private final float[] plane=new float[5];

    Atlas(AssetManager assets,Consumer<Facing> onFacing,Runnable loaded){
        this.assets=assets;this.onFacing=onFacing;this.loaded=loaded;
    }
    void reset(){angle=0;pitch=0;zoom=1;panX=panY=0;}
    private int shader(int type,String path) throws IOException {
        int id=glCreateShader(type);
        StringBuilder source=new StringBuilder();
        try(BufferedReader in=new BufferedReader(new InputStreamReader(assets.open("shaders/"+path),StandardCharsets.UTF_8))){
            for(String line;(line=in.readLine())!=null;)source.append(line).append('\n');
        }
        glShaderSource(id,source.toString());glCompileShader(id);
        int[] success=new int[1];glGetShaderiv(id,GL_COMPILE_STATUS,success,0);
        if(success[0]==0)throw new IOException(path+" "+glGetShaderInfoLog(id));
        return id;
    }
    private int program(String vertex,String fragment) throws IOException {
        int v=shader(GL_VERTEX_SHADER,vertex),f=shader(GL_FRAGMENT_SHADER,fragment);
        int p=glCreateProgram();glAttachShader(p,v);glAttachShader(p,f);glLinkProgram(p);
        glDeleteShader(v);glDeleteShader(f);
        int[] success=new int[1];glGetProgramiv(p,GL_LINK_STATUS,success,0);
        if(success[0]==0)throw new IOException(glGetProgramInfoLog(p));
        return p;
    }
    private static void upload(ReadableByteChannel input,int target,int buffer,int bytes,ByteBuffer chunk) throws IOException {
        glBindBuffer(target,buffer); glBufferData(target,bytes,null,GL_STATIC_DRAW);
        for(int offset=0;offset<bytes;){
            chunk.clear();chunk.limit(Math.min(chunk.capacity(),bytes-offset));
            while(chunk.hasRemaining())if(input.read(chunk)<0)throw new EOFException();
            chunk.flip();
            int n=chunk.remaining();
            glBufferSubData(target,offset,n,chunk);
            offset+=n;
        }
    }
    private void mesh() throws IOException {
        try(DataInputStream data=new DataInputStream(assets.open("groups.bin"))){
            for(int i=0;i<GROUPS;i++){start[i]=4*data.readInt();count[i]=data.readInt();}
        }
        try(DataInputStream data=new DataInputStream(assets.open("bounds.bin"))){
            for(float[] box:bounds)for(int i=0;i<6;i++)box[i]=data.readFloat();
        }
        full=new Geometry.AtlasBounds(bounds);
        int[] buffers=new int[2];
        glGenVertexArrays(1,buffers,0);vao=buffers[0];glBindVertexArray(vao);
        glGenBuffers(2,buffers,0);
        try(DataInputStream data=new DataInputStream(assets.open("mesh.bin",AssetManager.ACCESS_STREAMING))){
            int vertices=Integer.reverseBytes(data.readInt()),indices=Integer.reverseBytes(data.readInt());
            if(indices!=start[GROUPS-1]/4+count[GROUPS-1])throw new IOException("Index mismatch");
            ReadableByteChannel input=Channels.newChannel(data);
            ByteBuffer chunk=ByteBuffer.allocateDirect(256*1024).order(ByteOrder.nativeOrder());
            upload(input,GL_ARRAY_BUFFER,buffers[0],16*vertices,chunk);
            glVertexAttribPointer(0,3,GL_SHORT,false,16,0);glEnableVertexAttribArray(0);
            glVertexAttribPointer(1,3,GL_SHORT,true,16,8);glEnableVertexAttribArray(1);
            upload(input,GL_ELEMENT_ARRAY_BUFFER,buffers[1],4*indices,chunk);
        }
        glBindVertexArray(0);
        if(glGetError()!=GL_NO_ERROR)throw new IOException("Atlas GPU upload");
    }
    public void onSurfaceCreated(GL10 unused,EGLConfig config) {
        active=null;frame=null;
        try{
            body=program("body.vert","body.frag");
            background=program("frame.vert","background.frag");
            lens=program("frame.vert","lens.frag");
            marker=program("frame.vert","marker.frag");
            xLocation=location(body,"rowX");yLocation=location(body,"rowY");
            paintLocation=location(body,"paint");
            glGenTextures(3,textures,0);
            glPixelStorei(GL_UNPACK_ALIGNMENT,1);
            for(int i=0;i<3;i++){
                glActiveTexture(GL_TEXTURE0+i);
                glBindTexture(GL_TEXTURE_2D,textures[i]);
                glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);
                glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
                glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);
                glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
                glTexImage2D(GL_TEXTURE_2D,0,GL_R8,1,1,0,GL_RED,GL_UNSIGNED_BYTE,null);
            }
            mesh();
            glBlendFunc(GL_SRC_ALPHA,GL_ONE_MINUS_SRC_ALPHA);
            if(!loadedOnce){loadedOnce=true;loaded.run();}
        }catch(IOException e){throw new IllegalStateException(e);}
    }
    public void onSurfaceChanged(GL10 unused,int w,int h){width=w;height=h;glViewport(0,0,w,h);}
    private void plane(int index,int w,int h,ByteBuffer pixels,boolean resize){
        glActiveTexture(GL_TEXTURE0+index);
        if(resize)glTexImage2D(GL_TEXTURE_2D,0,GL_R8,w,h,0,GL_RED,GL_UNSIGNED_BYTE,pixels);
        else glTexSubImage2D(GL_TEXTURE_2D,0,0,0,w,h,GL_RED,GL_UNSIGNED_BYTE,pixels);
    }
    private void updateCamera(Video camera){
        if(active!=camera){
            active=camera;
            frame=null;
            // Discard allocated camera textures even if the GL context survives a pause.
            for(int i=0;i<3;i++)plane(i,1,1,null,true);
        }
        if(camera==null)return;
        Video.Frame f=camera.take();
        if(f==null)return;
        try{
            boolean resize=frame!=f.g;
            frame=f.g;
            plane(0,frame.w,frame.h,f.y,resize);
            plane(1,frame.w/2,frame.h/2,f.u,resize);
            plane(2,frame.w/2,frame.h/2,f.v,resize);
            active.fit.update(frame,f.points[0][0],f.time);
            latest=SystemClock.uptimeMillis();
        }finally{camera.release(f);}
    }
    private static int location(int p,String name){return glGetUniformLocation(p,name);}
    private void use(int program){
        glUseProgram(program); glUniform2f(location(program,"viewport"),width,height);
    }
    private static boolean show(int id,int m){
        boolean bone=id<=1 || (id>=10 && id<=21) || (id>=24 && id<=130);
        boolean head=id==1 || id==25 || (id>=106&&id<=112) || (id>=131&&id<=134) || id>=165;
        boolean cardiac=id==2 || id==5 || id==23;
        boolean organs=id==4 || (id>=6 && id<=8) || id==130 || (id>=159 && id<=164);
        switch(m){
            case 0:return id==0 || cardiac || organs || id==3 || id==22 || (id>=26&&id<=29) || (id>=110&&id<=130);
            case 1:return cardiac || id==0 || id==3;
            case 2:return id==0 || id==3 || id==4 || id==22 || id==5;
            case 3:return organs || id==0 || (id>=120 && id<=130);
            case 4:return id==9 || id==1 || (id>=10&&id<=13) || (id>=28&&id<=29) || (id>=106&&id<=130)
                        || (id>=133&&id<=138) || (id>=143&&id<=146) || id==157 || id==158 || id==172;
            case 5:return bone;
            case 7:return head || id==24;
            case 8:return bone || id==9 || (id>=131&&id<=159) || id>=167;
            default:return true;
        }
    }
    private void paint(int id,int m,float strength){
        float r=.9f,g=.84f,b=.70f,a=.92f;
        if(id==2||id==23){r=1;g=m==9?.70f:.31f;b=.16f;a=1;}
        else if(id==3||id==22||id==4){r=.31f;g=.75f;b=.76f;a=id==22?.37f:.8f;}
        else if(id==5){r=.95f;g=.40f;b=.24f;}
        else if(id==166){r=.84f;g=.69f;b=.83f;}
        else if(id>=6 && id<=8 || id>=160 && id<166){r=.90f;g=.57f;b=.31f;}
        else if(id>=131 || id==9){r=.9f;g=.43f;b=.30f;a=m==8 || m==4?.90f:.37f;}
        else if(id==0 || id==1 || id==25){a=m==5?.97f:m==1||m==2||m==3?.22f:.52f;}
        else if(m==8)a=.48f;
        glUniform4f(paintLocation,r,g,b,a*strength);
    }
    private static int layer(int id){
        if(id==2||id==23||id==166)return 0;
        if(id==3||id==22||id==4||id==5||(id>=6 && id<=8)||(id>=160&&id<166))return 1;
        if(id>=131 || id==9)return 3;
        return 2;
    }
    private void closeUp(FocusView view,float x,float y){
        FocusTarget t=view.target;
        float tilt=pitch;
        float radius=t.radius*(view.phase==2?4.6f:3.1f);
        glUniform2f(location(body,"offset"),x,y);
        glUniform1f(location(body,"scale"),view.fit(width,height)*zoom);
        glUniform2f(location(body,"elevation"),(float)Math.cos(tilt),(float)Math.sin(tilt));
        glUniform4f(location(body,"focus"),t.x,t.y,t.z,radius);
        glUniform1f(location(body,"jointRadius"),t.joint?t.radius:0);
        glUniform1i(location(body,"tracked"),0);
        glUniform1f(location(body,"halfWidth"),0);
        glUniform1f(location(body,"glow"),0);

        // Render the neighborhood with its own depth, then reveal the
        // selection even when it lies inside another surface.
        int context=location(body,"contextPass");
        if(!view.isolated){
            glUniform1i(context,1);
            for(int id=0;id<GROUPS;id++){
                float[] b=bounds[id];
                if(b[0]>t.x+radius || b[1]<t.x-radius || b[2]>t.y+radius ||
                   b[3]<t.y-radius || b[4]>t.z+radius || b[5]<t.z-radius)continue;
                glDrawElements(GL_TRIANGLES,count[id],GL_UNSIGNED_INT,start[id]);
            }
            glClear(GL_DEPTH_BUFFER_BIT);
        }
        glUniform1i(context,0);
        glUniform4f(paintLocation,1f,.71f,.30f,1f);
        for(int k=0;k<t.indices.length;k+=2)
            glDrawElements(GL_TRIANGLES,t.indices[k+1],GL_UNSIGNED_INT,4*t.indices[k]);
        glBindVertexArray(0);
        if(t.joint){
            glDisable(GL_DEPTH_TEST);
            use(marker);
            glUniform2f(location(marker,"center"),x,y);
            glDrawArrays(GL_TRIANGLES,0,3);
        }
    }

    public void onDrawFrame(GL10 unused){
        FocusView view=focus;
        Video camera=view==null?video:null;
        updateCamera(camera);
        long now=SystemClock.uptimeMillis();
        int m=mode;
        boolean live=frame!=null && now-latest<800;
        boolean rear=live && camera.fit.rear;
        boolean mirrored=live && camera.fit.mirrored;
        float turn=camera==null?(angle+(view==null && m==4?(float)Math.PI:0)):rear?(float)Math.PI:0;
        float cos=(float)Math.cos(turn),sin=(float)Math.sin(turn);
        // Study has its own angle. Live rotation and reflection already come from the sensor fit.
        Facing facing=camera==null?Facing.fromCosine(cos):rear?Facing.BACK:mirrored?Facing.MIRROR:null;
        if(facing!=lastFacing){lastFacing=facing;onFacing.accept(facing);}
        float horizontal=facing==null?1:facing.horizontalSign();
        boolean whole=m==5||m==6||m==8||m==9;
        float span=whole?full.height:m==7?330:m==1||m==2?540:m==3?680:960;
        float center=whole?full.center:m==7?1500:m==1||m==2?1210:m==3?1050:1190;
        // Use the open center of the transparent header when the crown fits.
        int inset=view!=null || camera!=null || (whole && headerGap>=height*.16f)
            ?0:Math.min(headerHeight,height/2);
        float scale=Math.min((height-inset)/span,width/(whole?full.width:m==7?280:565))*zoom;
        float x=width*(0.5f+panX),y=height*(0.5f+panY)+inset*.5f;
        if(live){
            scale=Math.min(width/(float)frame.width,height/(float)frame.height)*zoom;
            x-=0.5f*frame.width*scale;y-=0.5f*frame.height*scale;
        }
        glDisable(GL_DEPTH_TEST);glDisable(GL_BLEND);
        glClear(GL_DEPTH_BUFFER_BIT);
        use(background);
        glUniform1i(location(background,"live"),live?1:0);
        if(live){
            glUniform2f(location(background,"offset"),x,y);
            glUniform2f(location(background,"extent"),frame.width*scale,frame.height*scale);
            glUniform1i(location(background,"rotation"),frame.rotation);
            glUniform1i(location(background,"mirrored"),mirrored?1:0);
            glUniform1i(location(background,"planeY"),0);
            glUniform1i(location(background,"planeU"),1);
            glUniform1i(location(background,"planeV"),2);
        }
        glDrawArrays(GL_TRIANGLES,0,3);
        if(camera!=null && (!live || camera.fit.opacity<=0))return;
        float strength=opacity*(live?camera.fit.opacity:1);
        float glow=(m==9 || opening)?0.79f+0.16f*(float)Math.cos((now%6000)*0.0010472):0;
        glEnable(GL_DEPTH_TEST);glEnable(GL_BLEND);glBindVertexArray(vao);
        use(body);
        glUniform4f(location(body,"spin"),cos,sin,center,horizontal);
        if(view!=null){closeUp(view,x,y);return;}
        glUniform4f(location(body,"focus"),0,0,0,0);
        glUniform1f(location(body,"jointRadius"),0);
        glUniform1i(location(body,"contextPass"),0);
        glUniform1f(location(body,"glow"),glow);
        String stageName=stage;
        if(scan && Plane.directed(stageName)) Plane.sample(stageName,progress,plane);
        else if(scan) Plane.sample("up",.5f+.5f*(float)Math.cos((now%24000)*0.0002618),plane);
        else plane[4]=0;
        glUniform4fv(location(body,"plane"),1,plane,0);
        glUniform1f(location(body,"halfWidth"),plane[4]);
        glUniform2f(location(body,"offset"),x,y);
        glUniform1f(location(body,"scale"),scale);
        glUniform1i(location(body,"tracked"),live?1:0);
        for(int pass=0;pass<4;pass++)for(int id=0;id<GROUPS;id++){
            if(layer(id)!=pass || !show(id,m))continue;
            paint(id,m,strength);
            if(live){
                float[] matrix=camera.fit.group[id].row;
                glUniform3fv(xLocation,1,matrix,0);glUniform3fv(yLocation,1,matrix,3);
            }
            glDrawElements(GL_TRIANGLES,count[id],GL_UNSIGNED_INT,start[id]);
        }
        glBindVertexArray(0);
        if(glow>0 && !scan){
            glDisable(GL_DEPTH_TEST);
            Fit.Point heart=live?camera.fit.body.at(22,1227):new Fit.Point(horizontal*(22*cos-33*sin),center-1227);
            Fit.Point crown=live?camera.fit.head.at(0,1636):new Fit.Point(0,center-1636);
            use(lens);
            glUniform2f(location(lens,"heart"),heart.x*scale+x,heart.y*scale+y);
            glUniform2f(location(lens,"crown"),crown.x*scale+x,crown.y*scale+y);
            glUniform1f(location(lens,"glow"),glow*strength);
            float gain=stageName.equals("widen")?Math.min(1,progress*3):1;
            glUniform1f(location(lens,"opening"),opening?gain*strength:0);
            glDrawArrays(GL_TRIANGLES,0,3);
        }
    }
}
