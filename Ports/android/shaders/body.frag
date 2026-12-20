#version 300 es
precision highp float;
in mediump vec3 n;
in highp vec3 model;
uniform vec4 paint;
uniform vec4 focus;
uniform bool contextPass;
uniform float jointRadius;
uniform float glow;
uniform vec4 plane;
uniform float halfWidth;
out vec4 color;
void main() {
    vec3 N=normalize(n);
    float soft=clamp(dot(N,normalize(vec3(-0.4,0.7,0.8)))*0.58+0.63,0.28,1.2);
    float rim=pow(1.0-abs(N.z),3.0);
    float spark=pow(max(0.0,dot(N,normalize(vec3(-0.3,0.4,1.0)))),24.0);
    if (contextPass) {
        float distanceRatio=length(model-focus.xyz)/focus.w;
        if (distanceRatio>=1.0) discard;
        vec3 ghost=vec3(.14,.36,.39)*soft+vec3(.075,.17,.17)*rim;
        color=vec4(ghost,.70*(1.0-smoothstep(.49,1.0,distanceRatio)));
        return;
    }
    float radiance=exp(-0.000034*dot(model-vec3(22,-123,1227),model-vec3(22,-123,1227)));
    vec3 lit=paint.rgb*soft+vec3(0.08,0.21,0.23)*rim+vec3(0.16)*spark;
    lit+=vec3(1.0,0.55,0.09)*glow*radiance;
    float opacity=paint.a;
    if (jointRadius>0.0) {
        // Highlight the articulation, not the full length of both limbs.
        float range=length(model-focus.xyz)/jointRadius;
        if (range>=1.5) discard;
        opacity*=1.0-smoothstep(.65,1.5,range);
    }
    if(halfWidth>0.0) {
        float distanceToPlane=abs(dot(plane.xyz,model)-plane.w)/halfWidth;
        if (distanceToPlane>1.0) discard;
        float band=exp(-5.0*distanceToPlane*distanceToPlane);
        lit+=vec3(0.47,0.94,0.80)*band;
        opacity*=1.0-smoothstep(0.05,1.0,distanceToPlane);
    }
    color=vec4(lit,opacity);
}
