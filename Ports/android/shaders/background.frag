#version 300 es
precision highp float;
in vec2 point;
uniform sampler2D planeY,planeU,planeV;
uniform vec2 viewport,extent,offset;
uniform int rotation;
uniform bool mirrored;
uniform bool live;
out vec4 color;
void main() {
    vec2 d=point-0.5;
    vec3 background=vec3(0.016,0.033,0.043)+vec3(0.037,0.080,0.086)*exp(-9.0*dot(d,d));
    if (live) {
        vec2 uv=(point*viewport-offset)/extent;
        if (mirrored) uv.x=1.0-uv.x;
        if (rotation==90) uv=vec2(uv.y,1.0-uv.x);
        else if (rotation==180) uv=1.0-uv;
        else if (rotation==270) uv=vec2(1.0-uv.y,uv.x);
        if (all(greaterThanEqual(uv,vec2(0))) && all(lessThanEqual(uv,vec2(1)))) {
            float y=1.164*(texture(planeY,uv).r-0.062745);
            float u=texture(planeU,uv).r-0.50196;
            float v=texture(planeV,uv).r-0.50196;
            vec3 rgb=y+vec3(1.596*v,-0.392*u-0.813*v,2.017*u);
            background=mix(background,rgb,0.68);
        }
    }
    color=vec4(background,1.0);
}
