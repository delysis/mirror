use crate::{
    focus::Focus,
    pose::Image,
    rig::{self, Atlas, Facing, GROUPS},
};
use glam::{Mat3, Mat4, Vec2, Vec3};
use glow::{self as g, HasContext as _};
const VERT: &str = r#"#version 330 core
layout(location=0) in vec3 point;
layout(location=1) in vec3 normal;
uniform mat4 placement;
uniform mat3 basis;
out vec3 n;
out vec3 atlas;
void main(){
    gl_Position=placement*vec4(point/16.0,1.0);
    n=normalize(basis*normal);
    atlas=point/16.;
}"#;
const FRAG: &str = r#"#version 330 core
in vec3 n;
in vec3 atlas;
uniform vec4 section;
uniform vec4 joint;
uniform float thickness;
out vec4 pixel;
uniform vec4 color;
uniform float light;
void main(){
    float cut=abs(dot(atlas,section.xyz)-section.w);
    if(thickness>0. && cut>thickness) discard;
    vec3 N=normalize(n);
    vec3 L=normalize(vec3(-.48,-.6,-.86));
    float diffuse=max(0.,dot(N,L));
    float rim=pow(1.0-clamp(abs(N.z),0.,1.),3.);
    float highlight=pow(max(dot(N,normalize(L-vec3(0,0,1))),0.),24.);
    pixel=vec4(color.rgb*(.33+.73*diffuse+light)+vec3(.24,.42,.46)*rim+.16*highlight,color.a);
    if(joint.w>0.) {
        // Neighboring bone meshes are whole. Only illuminate the articulated ends.
        float d=length(atlas-joint.xyz)/joint.w;
        if(d>=1.04) discard;
        pixel.a*=1.-smoothstep(.52,1.04,d);
    }
    if(thickness>0.){
        float d=cut/thickness;
        pixel=vec4(pixel.rgb+vec3(.2,.56,.44)*(1.-smoothstep(.06,.32,d)),pixel.a*(1.-smoothstep(.52,1.,d)));
    }
}"#;
const SCREEN: &str = r#"#version 330 core
out vec2 uv;
void main(){
    vec2 xy=vec2((gl_VertexID<<1)&2,gl_VertexID&2);
    uv=vec2(xy.x,1.-xy.y);
    gl_Position=vec4(xy*2.-1.,0.,1.);
}"#;
const BACK: &str = r#"#version 330 core
in vec2 uv;
out vec4 pixel;
uniform sampler2D frame;
uniform vec2 extent;
uniform vec2 lamp;
uniform vec2 crown;
uniform float opening;
uniform int mode;
uniform float intensity;
void main(){
    vec2 offset=uv-.5;
    if(mode==2){
        vec2 d=(uv-lamp)*extent;
        float halo=exp(-dot(d,d)*.5);
        vec2 axis=(crown-lamp)*extent;
        float len=max(length(axis),.01);
        axis/=len;
        float side=abs(dot(d,vec2(axis.y,-axis.x)))/len;
        float h=dot(d,axis)/len;
        float beam=exp(-900.*side*side)*smoothstep(-.03,.09,h)*(1.-smoothstep(.96,1.05,h));
        float lens=length(vec2(side,2.3*(h-.96)))/.18;
        float glass=exp(-abs(lens-1.)*18.)+.18*(1.-smoothstep(.2,1.,lens));
        // 80 degrees each side. The fan starts at the crown.
        float fan=smoothstep(-.018,.036,h-1.-.176327*side)*exp(-1.45*length(d/len-axis));
        pixel=vec4(vec3(1.,.74,.25)+opening*glass*vec3(0.,.3,.74),
                   min(.78,halo*intensity+opening*(.70*beam+.53*fan+.72*glass)));
    }else if(mode==1){
        vec3 body=texture(frame,vec2(.5)+offset*extent).rgb;
        pixel=vec4(mix(vec3(.018,.05,.065),body,.68),1.);
    }else{
        pixel=vec4(vec3(.018,.039,.051)+vec3(.05,.096,.104)*exp(-dot(offset,offset)*10.),1.);
    }
}"#;

fn shaders(gl: &g::Context, vert: &str, frag: &str) -> Result<g::Program, String> {
    unsafe {
        let program = gl.create_program()?;
        for (kind, source) in [(g::VERTEX_SHADER, vert), (g::FRAGMENT_SHADER, frag)] {
            let shader = gl.create_shader(kind)?;
            gl.shader_source(shader, source);
            gl.compile_shader(shader);
            if !gl.get_shader_compile_status(shader) {
                return Err(gl.get_shader_info_log(shader));
            }
            gl.attach_shader(program, shader);
            gl.delete_shader(shader);
        }
        gl.link_program(program);
        if !gl.get_program_link_status(program) {
            return Err(gl.get_program_info_log(program));
        }
        Ok(program)
    }
}
pub struct Renderer {
    solid: g::Program,
    background: g::Program,
    geometry: g::VertexArray,
    quad: g::VertexArray,
    camera: g::Texture,
    pub atlas: Atlas,
}
impl Renderer {
    pub fn new(gl: &g::Context, mut atlas: Atlas) -> Result<Self, String> {
        let solid = shaders(gl, VERT, FRAG)?;
        let background = shaders(gl, SCREEN, BACK)?;
        // The GL context owns the buffers and programs until window close.
        unsafe {
            let quad = gl.create_vertex_array()?;
            let geometry = gl.create_vertex_array()?;
            gl.bind_vertex_array(Some(geometry));
            gl.bind_buffer(g::ARRAY_BUFFER, Some(gl.create_buffer()?));
            gl.buffer_data_u8_slice(g::ARRAY_BUFFER, &atlas.mesh[8..atlas.split], g::STATIC_DRAW);
            gl.bind_buffer(g::ELEMENT_ARRAY_BUFFER, Some(gl.create_buffer()?));
            gl.buffer_data_u8_slice(
                g::ELEMENT_ARRAY_BUFFER,
                &atlas.mesh[atlas.split..],
                g::STATIC_DRAW,
            );
            for (id, start) in [(0, 0), (1, 8)] {
                gl.enable_vertex_attrib_array(id);
                gl.vertex_attrib_pointer_f32(id, 3, g::SHORT, false, 16, start);
            }
            atlas.mesh = Vec::new();
            let camera = gl.create_texture()?;
            gl.bind_texture(g::TEXTURE_2D, Some(camera));
            for filter in [g::TEXTURE_MIN_FILTER, g::TEXTURE_MAG_FILTER] {
                gl.tex_parameter_i32(g::TEXTURE_2D, filter, g::LINEAR as i32)
            }
            Ok(Self {
                solid,
                background,
                geometry,
                quad,
                camera,
                atlas,
            })
        }
    }
    pub fn upload(&self, gl: &g::Context, image: &Image) {
        unsafe {
            gl.active_texture(g::TEXTURE0);
            gl.bind_texture(g::TEXTURE_2D, Some(self.camera));
            gl.tex_image_2d(
                g::TEXTURE_2D,
                0,
                g::RGBA8 as i32,
                image.w,
                image.h,
                0,
                g::RGBA,
                g::UNSIGNED_BYTE,
                g::PixelUnpackData::Slice(Some(&image.pixels)),
            );
        }
    }
    pub fn clear_camera(&self, gl: &g::Context) {
        self.upload(
            gl,
            &Image {
                w: 1,
                h: 1,
                pixels: vec![0; 4],
            },
        )
    }
    #[allow(clippy::too_many_arguments)]
    pub fn draw(
        &self,
        gl: &g::Context,
        window: Vec2,
        image: Option<(Vec2, Facing)>,
        rig: Option<&[Mat4; GROUPS]>,
        plate: usize,
        opacity: f32,
        time: f32,
        section: ([f32; 4], f32),
        opening: f32,
        focus: &Focus,
    ) {
        unsafe {
            gl.viewport(0, 0, window.x as i32, window.y as i32);
            gl.disable(g::SCISSOR_TEST);
            gl.disable(g::CULL_FACE);
            gl.disable(g::DEPTH_TEST);
            gl.disable(g::BLEND);
            gl.color_mask(true, true, true, true);
            gl.bind_vertex_array(Some(self.quad));
            let bg = |s| gl.get_uniform_location(self.background, s);
            gl.use_program(Some(self.background));
            gl.active_texture(g::TEXTURE0);
            gl.bind_texture(g::TEXTURE_2D, Some(self.camera));
            let extent = image.map_or(Vec2::ONE, |(size, facing)| {
                let mut extent = window / (rig::crop(window, size) * size);
                if facing == Facing::Mirror {
                    extent.x = -extent.x;
                }
                extent
            });
            gl.uniform_2_f32(bg("extent").as_ref(), extent.x, extent.y);
            gl.uniform_1_i32(bg("mode").as_ref(), i32::from(image.is_some()));
            gl.draw_arrays(g::TRIANGLES, 0, 3);
            let Some(rig) = rig else { return };
            let target = focus.current();
            let depth_range = (rig[0].x_axis.length() * 2000.).max(30000.);
            let projection = Mat4::from_translation(Vec3::new(-1., 1., 0.))
                * Mat4::from_scale(Vec3::new(2. / window.x, -2. / window.y, 1. / depth_range));
            gl.use_program(Some(self.solid));
            gl.bind_vertex_array(Some(self.geometry));
            gl.enable(g::DEPTH_TEST);
            gl.enable(g::BLEND);
            gl.blend_func(g::SRC_ALPHA, g::ONE_MINUS_SRC_ALPHA);
            let uniform = |s| gl.get_uniform_location(self.solid, s);
            let (clip, basis, ink, beam) = (
                uniform("placement"),
                uniform("basis"),
                uniform("color"),
                uniform("light"),
            );
            gl.uniform_4_f32_slice(uniform("section").as_ref(), &section.0);
            gl.uniform_1_f32(uniform("thickness").as_ref(), section.1);
            let joint = target
                .filter(|entry| entry.kind == "Joint")
                .map_or(glam::Vec4::ZERO, |entry| entry.center.extend(entry.radius));
            let joint_uniform = uniform("joint");
            let pulse = (time * 1.4).cos() * 0.10 + 0.31;
            // Depth prepass within each layer prevents the back surface of a
            // translucent bone from brightening its outline as it rotates.
            for pass in 0..3 {
                if target.is_some() && focus.solo && pass != 2 {
                    continue;
                }
                gl.uniform_4_f32_slice(
                    joint_uniform.as_ref(),
                    &if pass == 2 { joint } else { glam::Vec4::ZERO }.to_array(),
                );
                gl.depth_mask(true);
                gl.clear(g::DEPTH_BUFFER_BIT);
                for depth in [true, false] {
                    gl.depth_func(if depth { g::LESS } else { g::EQUAL });
                    gl.depth_mask(depth);
                    gl.color_mask(!depth, !depth, !depth, !depth);
                    let draw = |i: usize, first: i32, count: i32, col: [f32; 4]| {
                        gl.uniform_matrix_4_f32_slice(
                            clip.as_ref(),
                            false,
                            &(projection * rig[i]).to_cols_array(),
                        );
                        if !depth {
                            gl.uniform_matrix_3_f32_slice(
                                basis.as_ref(),
                                false,
                                &Mat3::from_mat4(rig[i]).to_cols_array(),
                            );
                            gl.uniform_4_f32(
                                ink.as_ref(),
                                col[0],
                                col[1],
                                col[2],
                                col[3] * opacity,
                            );
                            gl.uniform_1_f32(
                                beam.as_ref(),
                                if pass != 2 {
                                    0.
                                } else if target.is_some() {
                                    0.26
                                } else if plate == 9 {
                                    pulse
                                } else {
                                    0.
                                },
                            );
                        }
                        gl.draw_elements(g::TRIANGLES, count, g::UNSIGNED_INT, first * 4);
                    };
                    // Context is drawn first. A separate depth buffer for the
                    // actual structure keeps deep targets visible through it.
                    if let Some(item) = target
                        && pass == 2
                    {
                        for &(first, count) in &item.ranges {
                            draw(0, first, count, [1., 0.74, 0.28, 1.]);
                        }
                        continue;
                    }
                    for (i, group) in self.atlas.groups.iter().enumerate() {
                        let Some((layer, mut col)) =
                            rig::layer(if target.is_some() { 6 } else { plate }, i)
                        else {
                            continue;
                        };
                        if layer != pass {
                            continue;
                        }
                        if target.is_some() {
                            col = if layer == 0 {
                                [0.65, 0.86, 0.91, 0.33]
                            } else {
                                [0.34, 0.74, 0.72, 0.13]
                            };
                        }
                        draw(i, group.first, group.count, col);
                    }
                }
            }
            gl.depth_mask(true);
            gl.depth_func(g::LESS);
            gl.disable(g::DEPTH_TEST);
            if target.is_none() && plate == 9 && section.1 == 0. {
                let lamp = rig[2]
                    .transform_point3(if opening > 0. {
                        Vec3::new(7., -84., 1235.)
                    } else {
                        self.atlas.groups[2].pivot
                    })
                    .truncate()
                    / window;
                let spread = (rig[2].x_axis.length() * 95.).max(25.);
                gl.use_program(Some(self.background));
                gl.bind_vertex_array(Some(self.quad));
                gl.uniform_1_i32(bg("mode").as_ref(), 2);
                let crown = rig[1]
                    .transform_point3(Vec3::new(0., -64., 1636.))
                    .truncate()
                    / window;
                gl.uniform_2_f32(bg("crown").as_ref(), crown.x, crown.y);
                gl.uniform_1_f32(bg("opening").as_ref(), opening * opacity);
                gl.uniform_2_f32(bg("lamp").as_ref(), lamp.x, lamp.y);
                gl.uniform_2_f32(bg("extent").as_ref(), window.x / spread, window.y / spread);
                gl.uniform_1_f32(bg("intensity").as_ref(), pulse * opacity);
                gl.blend_func(g::SRC_ALPHA, g::ONE);
                gl.draw_arrays(g::TRIANGLES, 0, 3);
            }
            gl.blend_func(g::SRC_ALPHA, g::ONE_MINUS_SRC_ALPHA);
        }
    }
}
