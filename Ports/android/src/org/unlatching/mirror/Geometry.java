package org.unlatching.mirror;

/** Coordinates shared by the input tensor, preview and atlas. All image positions
 * are in upright pixels, x to the right, y down. MoveNet sees an unmirrored face.
 * The mirror transform is applied only when the fit and preview are displayed. */
final class Geometry {
    static final int N = 192;
    final int w,h,width,height,rotation;
    final boolean mirrored;
    final float span;
    Geometry(int w,int h,int rotation,boolean front) {
        if (rotation<0 || rotation>=360 || rotation%90!=0) throw new IllegalArgumentException();
        this.w=w; this.h=h; this.rotation=rotation; mirrored=front;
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
    float x(float result) {return width/2f+(mirrored?-1:1)*(result-0.5f)*span;}
    float y(float result) {return height/2f+(result-0.5f)*span;}
}
