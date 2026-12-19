#version 300 es
precision highp float;
out vec2 point;
void main(){
    vec2 p=vec2((gl_VertexID<<1)&2,gl_VertexID&2);
    gl_Position=vec4(2.0*p-1.0,0.0,1.0);
    point=vec2(p.x,1.0-p.y);
}
