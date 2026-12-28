override rain_visibility_transmission:f32=0.0;
// Depth-aware atmospheric integration. Dust is restricted to actual tagged sand/dry ground.
fn fog_density(world: vec3<f32>) -> f32 {
    let c=climate(world.xz);let s=storm_strength();let dry=dry_climate();
    let top=fog_ceiling+(c.a-0.5)*24.0+s*13.0;
    let fade_low=smoothstep(fog_ceiling-37.0,fog_ceiling-17.0,world.y);
    let fade_top=1.0-smoothstep(top-7.0,top+10.0,world.y);
    var detail=1.0;
    if summit_quality>0u {
        let q=(world.xz-weather_drift()*1.25)/20.0;
        let eddy=textureSampleLevel(weather_cells,weather_cells_sampler,(q+0.5)/128.0,0.0).g;
        detail=mix(0.55,1.30,smoothstep(0.16,0.86,eddy));
    }
    let humid=(0.10+0.90*humidity(c))*(0.009+s*0.033+select(0.0,0.012*s,frame.precipitation==2u)+select(0.0,0.023,front_demo));
    let arid=sand_power(world.xz)*0.020;
    return mix(humid,arid,dry)*fade_low*fade_top*detail;
}
fn mist_color() -> vec3<f32> {
    let day=weather_daylight();let s=storm_strength();let dry=dry_climate();
    let ambient=mix(vec3<f32>(0.031,0.045,0.071),vec3<f32>(0.48,0.58,0.63),day);
    let storm=mix(ambient,vec3<f32>(0.25,0.33,0.43),s*day*0.72);
    let aerosol=mix(vec3<f32>(0.072,0.050,0.031),vec3<f32>(0.72,0.54,0.30),day);
    return mix(mix(max(frame.fog_color,vec3<f32>(0.0)),storm,0.55),aerosol,dry*0.68);
}
fn air_mist(relative: vec3<f32>,distance: f32,ray: vec3<f32>,exposure: f32) -> f32 {
    if fog_amount<=0.001 || distance<3.0{return 0.0;}
    let lower=fog_ceiling-37.0;let upper=fog_ceiling+34.0;
    let camera=frame.camera_position;
    var start=2.5;var end=min(distance,240.0);
    if abs(ray.y)<0.001 {if camera.y<lower || camera.y>upper {return 0.0;}}
    else{let a=(lower-camera.y)/ray.y;let b=(upper-camera.y)/ray.y;start=max(start,min(a,b));end=min(end,max(a,b));}
    let span=end-start;if span<=0.0{return 0.0;}
    let count=select(select(3u,7u,summit_quality>0u),select(10u,12u,summit_quality>=4u),summit_quality>=3u);let ds=span/f32(count);var od=0.0;
    // Native probe in full daytime rain measured .880 local alpha at both
    // 95m water and 151m forest, before the later air/volume compositing.
    // Keep the genuine near optical path, softly compress only the excess
    // long-range rain optical depth. This is not a colour or native fog edit.
    let render_pair=frame.fog_render;
    let render_distance_metric=max(length(relative.xz),abs(relative.y));
    var boundary_gate=0.0;
    if render_pair.y>render_pair.x+0.01 {
        let render_ramp=clamp((render_distance_metric-render_pair.x)/(render_pair.y-render_pair.x),0.0,1.0);
        boundary_gate=1.0-smoothstep(0.35,0.97,render_ramp);
    }
    let rain_gate=select(0.0,clamp(rain_visibility_transmission,0.0,1.0)
        *smoothstep(0.18,0.72,frame.rain)
        *smoothstep(0.10,0.34,frame.sun_direction.y)
        *smoothstep(0.52,0.86,eye_exposure())
        *boundary_gate,
        frame.dimension==0 && frame.precipitation==1u && clear_air() &&
        frame.night_vision<=0.001 && frame.in_water<=0.001 &&
        frame.in_lava<=0.001 && distance>18.0);
    if rain_gate<=0.0 {
        for(var i=0u;i<count;i=i+1u){let point=camera+ray*(start+(f32(i)+0.5)*ds);od+=fog_density(point)*ds;}
        return min(0.88,1.0-exp(-max(0.0,od*fog_amount*exposure)))*smoothstep(3.0,13.0,distance);
    }
    var near_od=0.0;
    for(var i=0u;i<count;i=i+1u){
        let segment_start=start+f32(i)*ds;
        let point=camera+ray*(segment_start+0.5*ds);
        let segment_density=fog_density(point)*ds;
        od+=segment_density;
        // Fraction of this same segment before the 18-block near boundary.
        near_od+=segment_density*clamp((18.0-segment_start)/max(0.00001,ds),0.0,1.0);
    }
    let full_tau=max(0.0,od*fog_amount*exposure);
    let near_tau=clamp(near_od*fog_amount*exposure,0.0,full_tau);
    let far_tau=max(0.0,full_tau-near_tau);
    // A slightly deeper medium as the view recedes, and preserve heavier
    // thunder mood. Compression is monotonic in optical depth with no step.
    let far_budget=0.35+0.12*smoothstep(65.0,220.0,distance)
        +0.22*clamp(frame.thunder,0.0,1.0);
    let compressed_tau=near_tau+far_budget*(1.0-exp(-far_tau/far_budget));
    let final_tau=mix(full_tau,compressed_tau,rain_gate);
    return min(0.88,1.0-exp(-max(0.0,final_tau)))*smoothstep(3.0,13.0,distance);
}
fn drifting_dust(world: vec3<f32>,height: f32) -> f32 {
    // Two elongated fields in the wind's actual world-space basis, advected continuously.
    let direction=wind_dir();let side=vec2<f32>(-direction.y,direction.x);
    let q=world.xz-weather_drift()*6.0;
    let u=vec2<f32>(dot(q,direction)/10.0,dot(q,side)/1.15);
    let wav=0.25*sin(u.x*1.8+height*5.0);
    let n=textureSampleLevel(weather_cells,weather_cells_sampler,(u+vec2<f32>(0.5,wav+height*1.2))/128.0,0.0);
    let d=textureSampleLevel(weather_cells,weather_cells_sampler,(u*vec2<f32>(2.8,3.4)+vec2<f32>(13.7,height*4.1))/128.0,0.0).b;
    let streak=smoothstep(0.34,0.72,0.76*n.r+0.24*d);
    let puffs=smoothstep(0.35,0.80,n.g);
    let profile=exp(-height*2.7)*(0.36+0.64*smoothstep(0.0,0.16,height));
    return (0.025+streak*streak*2.0)*(0.35+puffs*0.65)*profile;
}
fn ground_streams(input: PostInput,position: vec3<f32>,distance: f32,ray: vec3<f32>) -> f32 {
    if !sand_streams || sand_amount<=0.001 || dry_climate()<0.5 || ray.y>=-0.006 || distance<0.70{return 0.0;}
    let xy=vec2<i32>(clamp(input.uv*frame.resolution,vec2<f32>(0.0),frame.resolution-1.0));
    let surface=surface_at(xy);
    if !surface.present || surface.data<0.40 || surface.normal.y<0.55{return 0.0;}
    let world=position+frame.camera_position;
    let power=sand_power(world.xz);
    let outdoor_surface=smoothstep(0.10,0.70,surface.smoothness);
    if outdoor_surface<0.01{return 0.0;}
    if power<0.01{return 0.0;}
    let c=climate(world.xz);let top=0.58+0.40*moving_gust(world.xz,c)+0.35*storm_strength();
    let span=min(min(top/max(-ray.y,0.04),13.0),distance-0.58);
    if span<=0.0{return 0.0;}
    let count=select(select(3u,6u,summit_quality>0u),select(8u,10u,summit_quality>=4u),summit_quality>=3u);let ds=span/f32(count);var od=0.0;
    for(var i=0u;i<count;i=i+1u){
        let t=(f32(i)+0.5)*ds;let at=world-ray*t;let h=max(0.0,-t*ray.y);
        od+=drifting_dust(at,h)*ds;
    }
    let fade=smoothstep(0.7,2.5,distance)*(1.0-smoothstep(65.0,145.0,distance));
    return min(0.85,1.0-exp(-max(0.0,od*power*surface.data*0.98)))*fade*outdoor_surface;
}
fn integrated_weather_weighted(input:PostInput,base:vec3<f32>,ownership:f32)->vec3<f32> {
    if input.depth<=0.0 || !clear_air(){return base;}
    let pos=view_position(input.uv,input.depth);let distance=length(pos);
    if distance<0.001{return base;}
    let ray=pos/distance;
    let xy=vec2<i32>(clamp(input.uv*frame.resolution,vec2<f32>(0.0),frame.resolution-1.0));
    let hit=surface_at(xy);
    let outdoor_hit=select(0.0,hit.smoothness,hit.present);
    let exposure=max(eye_exposure(),outdoor_hit*smoothstep(2.0,14.0,distance));
    var wet_base=base;
    if ownership>0.002 {wet_base=mix(base,rain_puddles(input,pos,distance,ray,hit,base),ownership);}
    // Polaris owns ordinary clear valley haze. Rain owns local storm and arid aerosol,
    // so cloud/valley/fog layers don't multiply in dry clear weather.
    let weather_weight=max(dry_climate(),smoothstep(0.04,0.45,storm_strength()));
    var rgb=mix(wet_base,mist_color(),air_mist(pos,distance,ray,exposure)*weather_weight);
    let dust=ground_streams(input,pos,distance,ray)*ownership;
    let dust_rgb=mix(vec3<f32>(0.13,0.080,0.038),vec3<f32>(0.75,0.54,0.28),weather_daylight());
    return mix(rgb,dust_rgb,dust);
}

fn integrated_weather(input:PostInput,base:vec3<f32>)->vec3<f32>{return integrated_weather_weighted(input,base,opaque_receiver_weight(input));}
