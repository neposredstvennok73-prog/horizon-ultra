// Horizon Ultra Weather: real terrain geometry, one root-weighted wind path.
// Retains Polaris water waves; the Rain gust field governs foliage.
override waving: bool = true;
override wave_strength: f32 = 1.0;
override water_waves: bool = true;
const WATER_AMPLITUDE: f32 = 0.06;

fn vertex(input: VertexInput) -> vec3<f32> {
    var p=input.position;
    let world=p+frame.camera_position;
    // Retain exact Polaris wave function so displacement matches water normals.
    if water_waves && input.fluid==1u && fract(world.y)>0.02 {
        p.y -= water_wave(world.xz,frame.time)*WATER_AMPLITUDE;
        return p;
    }
    if !outdoors_world() || input.fluid!=0u || !waving || wave_strength<=0.001 || wind_amount<=0.001 {
        return p;
    }
    // IDs 1..4 are specific flora and MAT_VINE is mapped separately; never
    // animate wet-ground, masonry, glass or water material IDs by accident.
    if input.material!=MAT_LEAVES && input.material!=MAT_PLANT && input.material!=MAT_TALL_LOWER &&
       input.material!=MAT_TALL_UPPER && input.material!=MAT_VINE {return p;}
    let exposure=smoothstep(0.28,0.86,input.light.y);
    // The pinned shadow vertex pipeline has no pack texture bindings; use the same
    // advected direction/time, with a continuous procedural cell for both passes.
    // Visible and shadow vertices must use exactly the same deformation.
    let q=(world.xz-weather_drift())/70.0;
    let c=vec4<f32>(0.5,0.5+0.5*sin(dot(q,vec2<f32>(0.83,0.61))),0.5+0.5*sin(dot(q,vec2<f32>(1.29,-0.73))+1.7),0.5);
    let gust=moving_gust(world.xz,c);
    let direction=wind_dir();
    let crosswind=vec2<f32>(-direction.y,direction.x);
    let time=weather_time();
    let phase=dot(world.xz,direction)*0.52;
    let flutter=sin(phase*1.47+time*WEATHER_OMEGA*1287.0);
    let wave=sin(phase+time*WEATHER_OMEGA*367.0);
    let lean=0.16+gust*0.65+0.18*flutter+0.10*wave+select(0.0,0.25,front_demo);
    let lateral=(direction*lean+crosswind*0.22*sin(phase+time*WEATHER_OMEGA*847.0))*exposure*wind_amount*wave_strength;
    // Suppress micro-motion and visible distance seam near chunk draw boundaries.
    let fade=1.0-smoothstep(80.0,140.0,length(input.position));
    let top=clamp(1.0-input.uv.y,0.0,1.0);
    var amount=0.0;
    switch input.material {
        case MAT_LEAVES: {amount=0.052;}
        case MAT_PLANT: {amount=0.17*top*top;}
        case MAT_TALL_LOWER: {amount=0.15*0.5*top;}
        case MAT_TALL_UPPER: {amount=0.15*(0.5+0.5*top);}
        case MAT_VINE: {amount=0.035;}
        default: {}
    }
    let bend=clamp(lateral,vec2<f32>(-2.5),vec2<f32>(2.5));
    return p+vec3<f32>(bend.x,-length(bend)*0.08,bend.y)*amount*fade;
}
