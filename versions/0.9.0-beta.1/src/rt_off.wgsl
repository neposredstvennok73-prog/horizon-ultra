// Hardware-independent material stage fallback. Keep raster/SSR/sky colour.
fn ultra_rt_shadow(p: vec3<f32>, offset_dir: vec3<f32>, ndl: f32, map_vis: f32) -> f32 {
    return map_vis;
}

fn ultra_rt_opaque_shadow(p:vec3<f32>,n:vec3<f32>,ndl:f32,map_vis:f32,width:f32)->f32 {
    return map_vis;
}
fn ultra_rt_opaque_shadow_refined(p:vec3<f32>,n:vec3<f32>,ndl:f32,map_vis:f32,width:f32,refinement:f32)->f32 {
    return map_vis;
}
fn ultra_rt_water_shadow(p:vec3<f32>,n:vec3<f32>,ndl:f32,map_vis:f32)->f32 {
    return map_vis;
}
fn ultra_rt_reflect(p: vec3<f32>, n: vec3<f32>, direction: vec3<f32>, fallback: vec3<f32>, reach: f32) -> vec3<f32> {
    return fallback;
}

fn ultra_rt_contact(p: vec3<f32>, n: vec3<f32>, base: vec3<f32>) -> vec3<f32> {
    return base;
}
fn ultra_flow_thickness(p:vec3<f32>,geom:vec3<f32>,ray:vec3<f32>,fallback:f32)->f32{return fallback;}

fn ultra_flow_contact(p:vec3<f32>,geom:vec3<f32>)->f32{return 0.0;}

fn ultra_rt_grass_contact(p:vec3<f32>,n:vec3<f32>,plant:bool)->f32{return 1.0;}

fn ultra_rt_enabled()->bool{return false;}
