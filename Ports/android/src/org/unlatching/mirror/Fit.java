package org.unlatching.mirror;

import java.util.Arrays;

/** A single-view articulated overlay. Each limb maps its endpoints independently,
 * so foreshortening affects the long axis without changing overall body scale.
 * This makes no claim to recover the unseen camera-depth component. */
final class Fit {
    static final class Point {
        final float x,y;
        Point(float x,float y) {this.x=x;this.y=y;}
        float distance(Point b) {return (float)Math.hypot(x-b.x,y-b.y);}
        Point blend(Point b,float weight) {
            return new Point(x+weight*(b.x-x), y+weight*(b.y-y));
        }
    }
    /** 2x3 transform of atlas (x,z) in millimetres to upright image pixels. */
    static final class Map {
        final float[] row=new float[6];
        void set(float xx,float xz,float yx,float yz,float x,float z,Point p) {
            row[0]=xx; row[1]=xz; row[2]=p.x-xx*x-xz*z;
            row[3]=yx; row[4]=yz; row[5]=p.y-yx*x-yz*z;
        }
        void anchor(Map from,float x,float z,Point p) {
            float[] m=from.row;
            set(m[0],m[1],m[3],m[4],x,z,p);
        }
        void segment(float x,float z,float endX,float endZ,Point a,Point b,
                     float thickness,int sign,Map fallback) {
            float dx=endX-x,dz=endZ-z,len=(float)Math.hypot(dx,dz);
            float u=b.x-a.x,v=b.y-a.y,n=a.distance(b);
            if (n < 1 || len < 1) { anchor(fallback,x,z,a);return; }
            // Keep a noisy keypoint from stretching a forearm across the body.
            float scale=Math.min(n/len,thickness*1.6f);
            dx/=len; dz/=len; u/=n; v/=n;
            float ortho=thickness*sign;
            set(u*scale*dx+v*ortho*dz, u*scale*dz-v*ortho*dx,
                v*scale*dx-u*ortho*dz, v*scale*dz+u*ortho*dx, x,z,a);
        }
        Point at(float x,float z) {
            return new Point(row[0]*x+row[1]*z+row[2],row[3]*x+row[4]*z+row[5]);
        }
    }

    final Map body=new Map(), head=new Map();
    final Map[] bones=new Map[12];
    final Map[] group=new Map[175];
    private final Point[] seen=new Point[17];
    private final long[] last=new long[17];
    private float scale;
    private long lastFit, prevFrame;
    private int turnFrames;
    boolean rear,mirrored;
    float opacity;
    Fit() {
        Arrays.fill(group,body);
        for (int i=0;i<bones.length;i++) group[10+i]=bones[i]=new Map();
        for (int i=30;i<=105;i++) group[i] = group[i<49?14:i<68?15:i<87?20:21];
        for (int i=0;i<2;i++) {
            group[135+i]=group[143+i]=group[10+i];
            group[145+i]=group[12+i];
            group[147+i]=group[14+i];
            group[151+i]=group[16+i];
            group[153+i]=group[18+i];
            group[155+i]=group[20+i];
        }
        group[1]=group[25]=group[131]=group[132]=head;
        for(int i=165;i<=174;i++)group[i]=head;
    }
    private static float bound(float v,float a,float b){return Math.min(b,Math.max(a,v));}
    private void chain(int side,int joint,int first,float ax,float az,float bx,float bz,float cx,float cz,int sign) {
        int k=first+side;
        Point a=body.at(ax,az);
        Point b=seen[joint-side];
        if (b==null) b=body.at(bx,bz);
        group[k].segment(ax,az,bx,bz,a,b,scale,sign,body);
        b=group[k].at(bx,bz);
        Point c=seen[joint+2-side];
        if (c==null) group[k+2].anchor(body,bx,bz,b);
        else group[k+2].segment(bx,bz,cx,cz,b,c,scale,sign,body);
        c=group[k+2].at(cx,cz);
        group[k+4].anchor(k<16?group[k+2]:body,cx,cz,c);
    }
    /** Time is the monotonic sensor timestamp in milliseconds. */
    void update(Geometry cam,float[][] points,long ms) {
        int side=cam.torsoSign(points);
        if(ms-prevFrame>800)turnFrames=0;
        if(side!=0 && (side<0)!=rear){
            // Hold the last fit while confirming a turn. Never interpolate landmarks
            // between the two opposite preview coordinate systems.
            if(prevFrame!=0 && ++turnFrames<3){hold(ms);return;}
            rear=side<0;
            Arrays.fill(seen,null);
            lastFit=0;opacity=0;
        }
        turnFrames=0;
        mirrored=cam.frontCamera && !rear;
        if(side==0 && lastFit!=0 && points[5][2]>=.25f && points[6][2]>=.25f){
            // A missing hip plus reversed shoulder labels must not invert the skeleton.
            float dx=(points[5][1]-points[6][1])*(mirrored?-1:1);
            float dy=points[5][0]-points[6][0];
            if(dx*body.row[0]+dy*body.row[3]<0){hold(ms);return;}
        }
        float dt=prevFrame==0?100:bound(ms-prevFrame,1,120);
        prevFrame=ms;
        for(int i=0;i<17;i++){
            float[] q=points[i];
            if(seen[i]!=null && ms-last[i]>200)seen[i]=null;
            if(!(q[2]>=0.25f))continue;
            float x=cam.x(q[1],mirrored), y=cam.y(q[0]);
            if(!(x>=0 && x<cam.width && y>=0 && y<cam.height))continue;
            Point p=new Point(x,y);
            if(seen[i]!=null){
                float travel=p.distance(seen[i])/cam.span;
                float alpha=1-(float)Math.exp(-dt/(travel>0.04f?35:85));
                p=seen[i].blend(p,alpha);
            }
            seen[i]=p;last[i]=ms;
        }
        Point l=seen[5],r=seen[6];
        if(l==null || r==null || l.distance(r)<0.055f*cam.span){
            hold(ms);
            return;
        }
        int sign=mirrored || rear?1:-1;
        float separation=l.distance(r);
        Point shoulder=l.blend(r,0.5f);
        float measured=separation/324f;
        Point hip=null;
        if(seen[11]!=null && seen[12]!=null){
            hip=seen[11].blend(seen[12],0.5f);
            float length=hip.distance(shoulder)/504f;
            if(length>measured*0.65f && length<measured*1.6f)
                measured=0.6f*length+0.4f*measured;
            else hip=null;
        }
        if(lastFit==0 || ms-lastFit>350)scale=measured;
        else scale += (1-(float)Math.exp(-dt/135))*(measured-scale);
        lastFit=ms;opacity=1;
        float u=(l.x-r.x)*scale/separation,v=(l.y-r.y)*scale/separation;
        float upX=-sign*v,upY=sign*u;
        if(hip!=null){
            // Permit sideways trunk motion independently of a shoulder shrug.
            // Reject contradictory axes and very short estimates during occlusion.
            float sx=(shoulder.x-hip.x)/504,sy=(shoulder.y-hip.y)/504;
            float agreement=(sx*upX+sy*upY)/(scale*scale);
            if(agreement>.6f && agreement<1.4f){
                upX=sx; upY=sy;
            }
        }
        body.set(u,upX,v,upY,0,1315,shoulder);
        if(seen[1]!=null && seen[2]!=null && seen[1].distance(seen[2])>4){
            Point eyes=seen[1].blend(seen[2],0.5f);
            float span=seen[1].distance(seen[2]);
            float s=bound(span/60.84f,scale*.86f,scale*1.22f);
            float x=(seen[1].x-seen[2].x)*s/span,y=(seen[1].y-seen[2].y)*s/span;
            // Limit independent face correction to the length of the neck.
            Point reference=body.at(-0.66f,1517.74f);
            float error=reference.distance(eyes);
            if(error>100*scale) eyes=reference.blend(eyes,100*scale/error);
            head.set(x,-sign*y,y,sign*x,-0.66f,1517.74f,eyes);
        } else head.anchor(body,-0.66f,1517.74f,body.at(-0.66f,1517.74f));
        for(int i=0;i<2;i++) {
            int t=i==0?-1:1;
            chain(i,8,10,t*162,1315,t*212,1040,t*252,810,sign);
            chain(i,14,16,t*87,811,t*73,374,t*74,-3,sign);
        }
    }
    private void hold(long ms) {
        prevFrame=ms;
        opacity=lastFit==0?0:bound(1-(ms-lastFit)/300f,0,1);
    }
}
