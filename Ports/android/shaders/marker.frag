#version 300 es
precision highp float;
in vec2 point;
uniform vec2 viewport,center;
out vec4 color;
void main(){
    float r=length(point*viewport-center)/max(11.0,min(viewport.x,viewport.y)*.041);
    float rim=abs(r-.87);
    float ink=max(1.0-smoothstep(.28,.37,r),1.0-smoothstep(.12,.21,rim));
    float light=max(1.0-smoothstep(.14,.21,r),1.0-smoothstep(.038,.098,rim));
    color=vec4(mix(vec3(.015,.075,.085),vec3(.38,1.0,.89),light),ink);
}
