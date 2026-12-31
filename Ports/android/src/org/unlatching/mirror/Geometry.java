package org.unlatching.mirror;

/** Coordinates shared by the input tensor, preview and atlas. All image positions
 * are in upright pixels, x to the right, y down. MoveNet sees an unmirrored face.
 * The mirror transform is applied only when the fit and preview are displayed. */
final class Geometry {
    static final int N = 192;
    enum Facing {
        MIRROR, PROFILE, BACK;

        // A float quarter-turn can land just either side of zero.
        static Facing fromCosine(float cosine) {
            return cosine>1e-5f?MIRROR:cosine< -1e-5f?BACK:PROFILE;
        }

        float horizontalSign() {return this==MIRROR?-1:1;}
    }

    /** Stable fit for every yaw about the atlas axis (x=0, y=-90 mm). */
    static final class AtlasBounds {
        final float center,height,width;
        AtlasBounds(float[][] boxes) {
            float low=Float.POSITIVE_INFINITY,high=Float.NEGATIVE_INFINITY,radius=0;
            for(float[] box:boxes){
                low=Math.min(low,box[4]);high=Math.max(high,box[5]);
                float x=Math.max(-box[0],box[1]),y=Math.max(-box[2]-90,box[3]+90);
                radius=Math.max(radius,(float)Math.hypot(x,y));
            }
            center=(low+high)*.5f;
            height=(high-low)/.9f;
            width=2*radius/.9f;
        }
    }

    final int w,h,width,height,rotation;
    final boolean frontCamera;
    final float span;
    Geometry(int w,int h,int rotation,boolean front) {
        if (rotation<0 || rotation>=360 || rotation%90!=0) throw new IllegalArgumentException();
        this.w=w; this.h=h; this.rotation=rotation; frontCamera=front;
        width=rotation%180==0?w:h; height=rotation%180==0?h:w;
        span=Math.max(width,height);
    }
    // Inverse clockwise display rotation, for sampling the raw sensor.
    int source(int x,int y) {
        switch(rotation) {
            case 90:return (h-1-x)*w+y;
            case 180:return (h-1-y)*w+w-1-x;
            case 270:return x*w+w-1-y;
            default:return y*w+x;
        }
    }
    int tensorPixel(int x,int y) {
        float u=(x+0.5f-N/2)*span/N+width/2f;
        float v=(y+0.5f-N/2)*span/N+height/2f;
        if (u<0 || u>=width || v<0 || v>=height) return -1;
        return source((int)u,(int)v);
    }
    float x(float result,boolean mirrored) {return width/2f+(mirrored?-1:1)*(result-0.5f)*span;}
    float y(float result) {return height/2f+(result-0.5f)*span;}

    // Signed width perpendicular to the trunk, in the upright, unreflected input.
    // Require agreement at both ends so a shrug or one swapped pair cannot flip the view.
    int torsoSign(float[][] points) {
        float[] l=points[5],r=points[6],lh=points[11],rh=points[12];
        if(!reliable(l)||!reliable(r)||!reliable(lh)||!reliable(rh))return 0;
        float dx=(lh[1]+rh[1]-l[1]-r[1])*.5f,dy=(lh[0]+rh[0]-l[0]-r[0])*.5f;
        float length=(float)Math.hypot(dx,dy);
        if(length<.08f)return 0;
        float shoulders=((l[1]-r[1])*dy-(l[0]-r[0])*dx)/length;
        float hips=((lh[1]-rh[1])*dy-(lh[0]-rh[0])*dx)/length;
        if(Math.abs(shoulders)<Math.max(.055f,length*.20f) ||
           Math.abs(hips)<Math.max(.03f,length*.10f) || hips*shoulders<=0)return 0;
        return shoulders>0?1:-1;
    }
    private boolean reliable(float[] p) {
        float x=x(p[1],false),y=y(p[0]);
        return p[2]>=.45f && x>=0 && x<width && y>=0 && y<height;
    }
}
