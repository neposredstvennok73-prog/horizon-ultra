override sun_glare:f32=0.10;
fn post(input:PostInput)->vec4<f32>{
    if summit_quality==0u || sun_glare<=0.001 || !mountains() || frame.eye_in!=0u || frame.sun_direction.y<=0.0{return vec4<f32>(0.0);}
    let d=horizon_view_direction(input.uv);let sun=frame.sun_direction;let mu=max(0.0,dot(d,sun));
    if mu<0.83{return vec4<f32>(0.0);}
    let clip=frame.projection*frame.view*vec4<f32>(sun,0.0);if clip.w<=0.01{return vec4<f32>(0.0);}
    let uv=clip.xy/clip.w*vec2<f32>(0.5,-0.5)+0.5;
    if any(uv<=vec2<f32>(0.0)) || any(uv>=vec2<f32>(1.0)){return vec4<f32>(0.0);}
    var visible=0.0;for(var i=0;i<9;i++){let offset=vec2<f32>(f32(i%3)-1.0,f32(i/3)-1.0)*0.010;visible+=select(0.0,1.0,depth_at(uv+offset)==0.0);}
    let glare=linear_color(direct_light())*visible/9.0*sun_glare*(pow(mu,85.0)+0.15*pow(mu,18.0))*cloud_transmission(vec3<f32>(0.0));
    return vec4<f32>(glare,1.0);
}
