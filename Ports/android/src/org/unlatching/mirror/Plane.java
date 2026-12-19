package org.unlatching.mirror;

/** Cut a plane in atlas millimetres. Normal, offset and half-width are shared by
 * all bones, including the projected limbs. */
final class Plane {
    static boolean directed(String name){
        switch(name){
            case "down":case "up":case "posterior":case "anterior":case "rightward":
            case "leftward":case "turn":case "volume":return true;
            default:return false;
        }
    }
    static void sample(String name,float t,float[] result){
        float x=0,y=0,z=0,d=0,half=46;
        float u=Math.max(0,Math.min(t,1))*2-1;
        switch(name){
            case "up":case "down":
                z=1;d=780+u*(name.equals("up")?850:-850);break;
            case "posterior":case "anterior":
                y=1;d=-94+u*(name.equals("posterior")?126:-126);half=20;break;
            case "rightward":case "leftward":
                x=1;d=u*(name.equals("leftward")?320:-320);half=32;break;
            case "turn":
                x=(float)Math.sin(Math.PI*u);y=(float)Math.cos(Math.PI*u);d=-94*y;half=29;break;
            case "volume":
                y=1;d=-94;half=29+425*(u+1)*.5f;break;
            default:half=0;
        }
        result[0]=x;result[1]=y;result[2]=z;result[3]=d;result[4]=half;
    }
}
