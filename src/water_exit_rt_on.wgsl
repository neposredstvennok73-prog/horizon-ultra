// Optional ONE nearest interface query, only for unresolved upward paths.
// Exposes no special API to the raster variant. Solid + translucent nearest
// intersection prevents misidentifying a pool behind a ceiling or glass.
fn aquatic_rt_exit(origin:vec3<f32>,ray:vec3<f32>,reach:f32)->f32 {
    if frame.has_ray_tracing!=1u || rt_mode==0u || summit_quality<2u ||
       frame.eye_in!=1u || ray.y<0.20 || frame.ray_distance<2.0 {return -1.0;}
    let cap=min(reach,min(36.0,frame.ray_distance*0.78));
    if cap<=0.10 {return -1.0;}
    let hit=trace_layers(origin+ray*0.025,ray,cap,RAY_SOLID|RAY_TRANSLUCENT);
    if hit.distance>0.025 && hit.fluid==1u && abs(hit.normal.y)>0.55 {return hit.distance+0.025;}
    return -1.0;
}
