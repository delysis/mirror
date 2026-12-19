#version 300 es
precision highp float;
in vec2 point;
uniform vec2 viewport,heart,crown;
uniform float glow,opening;
out vec4 color;
void main(){
    vec2 axis=crown-heart;
    float lengthPx=max(1.0,length(axis));
    axis/=lengthPx;
    vec2 d=(point*viewport-heart)/lengthPx;
    float side=abs(dot(d,vec2(axis.y,-axis.x)));
    float height=dot(d,axis);
    float light=exp(-6.0*length(d))*glow;
    float beam=exp(-side*side*810.0)*smoothstep(-0.04,0.14,height)*(1.0-smoothstep(0.96,1.06,height));
    float edge=height-1.0-side*0.176327;
    float fan=smoothstep(-0.03,0.04,edge)*exp(-1.28*length(d-axis));
    float arc=exp(-120.0*abs(length(vec2(side,(height-0.97)*2.0))-0.17));
    color=vec4(vec3(1.0,0.78,0.31)+vec3(0.0,0.16,0.42)*arc,
               min(0.74,0.42*light+opening*(0.66*beam+0.5*fan+0.64*arc)));
}
