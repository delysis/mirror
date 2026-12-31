package org.unlatching.mirror;

import org.unlatching.mirror.Geometry.Facing;

public final class GeometryTest {
    static void near(float a,float b) {
        if (Math.abs(a-b)>0.03f || Float.isNaN(a))throw new AssertionError(a+" != "+b);
    }
    static void point(Fit.Point p,float x,float y) {near(p.x,x);near(p.y,y);}
    static void orbit() {
        for(int degrees=-720;degrees<=720;degrees++){
            float yaw=(float)Math.toRadians(degrees);
            float cosine=(float)Math.cos(yaw);
            Facing side=Facing.fromCosine(cosine);
            int angle=Math.abs(Math.floorMod(degrees+180,360)-180);
            assert side==(angle<90?Facing.MIRROR:angle>90?Facing.BACK:Facing.PROFILE);
            // Atlas +X is anatomical left, which stays on screen left from both hemispheres.
            assert angle==90 ? side.horizontalSign()==1 : side.horizontalSign()*cosine<0;
        }
        assert Facing.fromCosine(1e-5f)==Facing.PROFILE;
        assert Facing.fromCosine(-1e-5f)==Facing.PROFILE;
    }
    static void rotations() {
        for(int rotation:new int[]{0,90,180,270}){
            Geometry g=new Geometry(640,480,rotation,true);
            boolean[] visited=new boolean[g.w*g.h];
            int n=0;
            for(int y=0;y<g.height;y++)for(int x=0;x<g.width;x++){
                int ix=g.source(x,y);
                assert ix>=0 && ix<visited.length && !visited[ix];
                visited[ix]=true;
            }
            int expected=new int[]{0,479*640,640*480-1,639}[rotation/90];
            assert g.source(0,0)==expected;
            for(int i=0;i<192*192;i++)if(g.tensorPixel(i%192,i/192)>=0)n++;
            assert n==192*144;
        }
    }
    static void set(float[][] pose,int i,float x,float y){
        pose[i]=new float[]{y/640f,.125f+x/640f,.98f};
    }
    static float[][] stance(int direction) {
        float[][] pose=new float[17][3];
        set(pose,5,195+direction*81,185);set(pose,6,195-direction*81,185);
        set(pose,11,195+direction*43.5f,437);set(pose,12,195-direction*43.5f,437);
        return pose;
    }
    static void liveTurns(boolean frontCamera) {
        Geometry camera=new Geometry(640,480,90,frontCamera);
        float[][] front=stance(1),rear=stance(-1),profile=stance(0);
        assert camera.torsoSign(front)==1 && camera.torsoSign(rear)==-1;
        assert camera.torsoSign(profile)==0;
        float[][] lean=stance(-1);
        for(int i:new int[]{5,6,11,12}){
            float x=lean[i][1],y=lean[i][0];
            lean[i][1]=1-y;lean[i][0]=x;
        }
        assert camera.torsoSign(lean)==-1;
        float[][] swapped=stance(1);
        swapped[5]=rear[5];swapped[6]=rear[6];
        assert camera.torsoSign(swapped)==0;
        float[][] hidden=stance(1);
        hidden[11][2]=.1f;
        assert camera.torsoSign(hidden)==0;

        Fit f=new Fit();
        f.update(camera,front,1000);
        assert !f.rear && f.mirrored==frontCamera;
        f.update(camera,rear,1033);
        f.update(camera,rear,1066);
        assert !f.rear && f.mirrored==frontCamera;
        f.update(camera,front,1099);
        for(int i=1;i<=3;i++)f.update(camera,rear,1099+i*33);
        assert f.rear && !f.mirrored;
        point(f.body.at(162,1315),114,185);
        point(f.body.at(0,811),195,437);
        f.update(camera,new float[17][3],1560);
        assert f.rear && !f.mirrored && f.opacity==0;
        f.update(camera,rear,1593);
        point(f.body.at(162,1315),114,185);
        f.update(camera,front,1626);
        f.update(camera,hidden,1659);
        point(f.body.at(162,1315),114,185);
        point(f.body.at(0,811),195,437);
        f.update(camera,front,1692);
        f.update(camera,front,1725);
        assert f.rear && !f.mirrored;
        f.update(camera,front,1758);
        assert !f.rear && f.mirrored==frontCamera;
        point(f.body.at(162,1315),frontCamera?204:276,185);
        point(f.body.at(0,811),frontCamera?285:195,437);
        Fit initial=new Fit();
        initial.update(camera,rear,1000);
        assert initial.rear && !initial.mirrored;
        point(initial.body.at(162,1315),114,185);
    }
    static void articulated(boolean front) {
        Geometry camera=new Geometry(640,480,90,front);
        float[][] pose=new float[17][3];
        set(pose,5,321,185);set(pose,6,159,185);
        set(pose,7,382,260);set(pose,8,125,300);
        set(pose,9,338,335);set(pose,10,76,385);
        set(pose,11,283.5f,437);set(pose,12,196.5f,437);
        set(pose,13,285,531);set(pose,14,195,531);
        set(pose,15,295,638);set(pose,16,185,638);
        set(pose,1,256,73);set(pose,2,224,73);
        Fit f=new Fit();
        f.update(camera,pose,1000);
        assert f.opacity==1;
        point(f.body.at(-162,1315),front?321:159,185);
        point(f.body.at(162,1315),front?159:321,185);
        point(f.head.at(-.66f,1517.74f),240,73);
        point(f.group[10].at(-212,1040),front?355:125,300);
        point(f.group[12].at(-212,1040),front?355:125,300);
        point(f.group[12].at(-252,810),front?404:76,385);
        point(f.group[14].at(-252,810),front?404:76,385);
        point(f.group[16].at(-73,374),front?285:195,531);
        point(f.group[19].at(74,-3),front?185:295,638);
        // Arm movement must never set torso scale.
        for(int i=1;i<=100;i++){
            set(pose,9,110+i*2,30+i);set(pose,10,310-i*2,45+i);
            f.update(camera,pose,1000+i*33);
            point(f.body.at(-162,1315),front?321:159,185);
            point(f.body.at(162,1315),front?159:321,185);
            for(Fit.Map m:f.group)for(float q:m.row)assert Float.isFinite(q);
        }
        pose[10][2]=0;pose[8][2]=0;
        f.update(camera,pose,4600);
        point(f.group[10].at(-212,1040),front?346:134,322.5f);
        pose[5][2]=0;
        f.update(camera,pose,5000);
        assert f.opacity==0;
    }
    static void planes(){
        float[] data=new float[5];
        for(String mode:new String[]{"up","down","leftward","rightward","posterior","anterior","turn","volume"}){
            assert Plane.directed(mode);
            for(int i=0;i<=100;i++){
                Plane.sample(mode,i/100f,data);
                near(data[0]*data[0]+data[1]*data[1]+data[2]*data[2],1);
                assert data[4]>0;
            }
        }
        Plane.sample("down",0,data);near(data[3],1630);
        Plane.sample("down",1,data);near(data[3],-70);
        Plane.sample("rightward",0,data);near(data[3],320);
        Plane.sample("posterior",1,data);near(data[3],32);
    }
    public static void main(String[] args) {
        orbit();rotations();liveTurns(true);liveTurns(false);articulated(true);articulated(false);planes();
        System.out.println("PASS   atlas orbit, sensor rotations, tensor padding, front/rear registration, joints, arm sweeps, occlusion and directed planes");
    }
}
