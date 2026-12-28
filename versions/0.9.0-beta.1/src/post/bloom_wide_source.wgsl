// R17B optional wide glow source at quarter size. Exact 4x4 HDR coverage,
// only visible opaque tagged emitters. No sky/aperture, untagged daylight,
// translucent layers, or invented light sources in the broad lobe.
override bloom_wide:f32=0.0;
override bloom:f32=0.065;
fn post(input:PostInput)->vec4<f32>{
    if summit_quality==0u || bloom_wide<=0.001 || bloom<=0.001 || frame.eye_in!=0u {return vec4<f32>(0.0);}
    let size=vec2<i32>(textureDimensions(scene_depth));
    let opaque_size=vec2<i32>(textureDimensions(opaque_depth));
    if any(size<=vec2<i32>(1)) || any(opaque_size!=size){return vec4<f32>(0.0);}
    let lo=vec2<i32>(floor(input.uv*vec2<f32>(size)))-vec2<i32>(2);
    var sum=vec3<f32>(0.0);
    var lava_coverage=0.0;
    for(var j=0;j<4;j++){
        for(var i=0;i<4;i++){
            let p=lo+vec2<i32>(i,j);
            if any(p<vec2<i32>(0)) || any(p>=size){continue;}
            let surface=surface_at(p);
            if !surface.present || surface.data>= -0.25 {continue;}
            let sd=textureLoad(scene_depth,p,0);
            let od=textureLoad(opaque_depth,p,0);
            if sd<=0.0 || od<=0.0 {continue;}
            let relative=abs(sd-od)/max(0.000001,max(sd,od));
            if relative>=0.012 {continue;}
            let hdr=max(textureLoad(scene_color,p,0).rgb,vec3<f32>(0.0));
            let opaque=max(textureLoad(opaque_color,p,0).rgb,vec3<f32>(0.0));
            let visible=(1.0-smoothstep(0.002,0.012,relative))*
                (1.0-smoothstep(0.014,0.065,length(display_color(hdr)-display_color(opaque))));
            let peak=max(hdr.r,max(hdr.g,hdr.b));
            // True lava material has a dedicated -1 tag, native lamp/torch
            // source -0.45. Only incandescent HDR fissures feed the wide
            // lobe; flat orange plates retain the narrow original glow.
            let lava=surface.data< -0.75;
            let lamp_knee=smoothstep(0.18,0.95,peak);
            let lava_knee=smoothstep(1.00,1.62,peak)*
                smoothstep(0.30,0.58,luminance(hdr));
            let knee=select(lamp_knee,0.45*lava_knee,lava);
            // Carry visible projected lava occupancy independently of heat,
            // so a contiguous bright surface cannot saturate the broad halo.
            lava_coverage+=select(0.0,visible,lava);
            // Bounded linear radiance; hue preserved, no emitter pixel
            // duplication from bilinear/tag mismatch or untagged neighbors.
            let bounded=hdr*min(1.0,3.5/max(peak,0.00001));
            sum+=bounded*(3.0*visible*knee);
        }
    }
    return vec4<f32>(sum/16.0,lava_coverage/16.0);
}
