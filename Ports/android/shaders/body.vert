#version 300 es
layout(location=0) in vec3 atlas;
layout(location=1) in vec3 normal;
uniform vec2 viewport;
uniform vec3 rowX, rowY;
uniform vec4 spin; // cosine, sine, vertical center, horizontal sign
uniform vec4 focus;
uniform vec2 elevation;
uniform vec2 offset;
uniform float scale;
uniform bool tracked;
out mediump vec3 n;
out highp vec3 model;
void main() {
    vec3 p=atlas/16.0;
    model=p;
    vec3 lateral=spin.w*vec3(spin.x,spin.y,0.0);
    vec3 depth=vec3(-spin.y,spin.x,0.0);
    vec2 xy;
    vec3 up=vec3(0.0,0.0,1.0);
    if (focus.w>0.0) {
        p-=focus.xyz;
        up=depth*elevation.y+up*elevation.x;
        depth=depth*elevation.x-vec3(0.0,0.0,elevation.y);
        xy=vec2(dot(p,lateral),-dot(p,up));
    } else if (tracked) {
        vec3 coordinates=vec3(p.x,p.z,1.0);
        xy=vec2(dot(rowX,coordinates),dot(rowY,coordinates));
    } else {
        xy=vec2(dot(p+vec3(0.0,90.0,0.0),lateral),spin.z-p.z);
    }
    vec2 pixel=xy*scale+offset;
    gl_Position=vec4(2.0*pixel.x/viewport.x-1.0,1.0-2.0*pixel.y/viewport.y,dot(p,depth)/800.0,1.0);
    n=vec3(dot(normal,lateral),dot(normal,up),-dot(normal,depth));
}
