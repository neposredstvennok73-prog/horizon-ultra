// Native world-space rain/snow quad. The accompanying resource pack REPLACES the old textures.
// Native coverage comes from the new RGBA atlas and the renderer depth-tests each streak.
fn weather(input: WeatherInput) -> vec4<f32> {
    if disable_precipitation || !outdoors_world() || precipitation_amount<=0.001 || input.color.a<0.1001 {
        return vec4<f32>(0.0);
    }
    let world=input.position+frame.camera_position;
    let c=climate(world.xz);
    let gust=moving_gust(world.xz,c);
    let dist=length(input.position);
    let sun=weather_daylight();
    let sky=smoothstep(0.18,0.92,input.light.y);
    let block=clamp(input.light.x,0.0,1.0);
    let local=0.65+0.35*smoothstep(0.22,0.82,c.r)+0.12*gust;
    let density=mix(1.0,local,rain_variation);
    let depth=1.0-smoothstep(22.0,78.0,dist);
    let very_near=smoothstep(0.25,1.35,dist);
    let power=0.92+0.20*storm_strength();
    let edge=smoothstep(0.1001,0.26,input.color.a);
    if input.snow {
        let luminance=(0.21+0.79*sun)*mix(0.08,1.0,sky);
        let light=vec3<f32>(0.80,0.88,0.98)*luminance + vec3<f32>(0.30,0.16,0.07)*block*block;
        let soft=mix(1.0,edge,snow_softness);
        let alpha=clamp(input.color.a*soft*smoothstep(0.65,2.10,dist)*depth*power*density*precipitation_amount*1.18,0.0,0.93);
        return vec4<f32>(light*input.color.rgb,alpha);
    }
    // Native weather geometry is already depth-tested. No per-screen overlay or
    // quad/UV setter exists here: the companion atlas defines the actual streak silhouettes.
    // Coherent, world-anchored packets of rain vary intensity rather than flickering individual pixels.
    let storm=storm_strength();
    let wet_front=smoothstep(0.20,0.83,c.r);
    let wind=wind_dir();
    let advect=world.xz-weather_drift();
    let band=smoothstep(0.18,0.83,0.5+0.5*sin(dot(advect,wind)*0.41+c.g*3.8));
    let cross_band=0.5+0.5*sin(dot(advect,vec2<f32>(-wind.y,wind.x))*0.32+c.b*5.1);
    let packet=mix(0.66,1.0,smoothstep(0.14,0.90,0.59*band+0.41*cross_band));
    let near_fade=smoothstep(0.45,1.7,dist);
    let near_glint=1.0-smoothstep(3.5,20.0,dist);
    let distance_fade=1.0-smoothstep(25.0,68.0,dist);
    // Distant small drops remain subtle; sparse close drops may catch a little extra light.
    let depth_weight=mix(0.77,1.0,near_glint);
    let gust_weight=mix(1.0,packet*(0.84+0.18*wet_front+0.14*gust),rain_variation);
    let head=smoothstep(0.30,0.68,input.color.a);
    let edge_r=smoothstep(0.1001,0.27,input.color.a);
    let contrast=mix(1.0,0.96+0.18*near_glint+0.14*head*near_glint,rain_detail);
    let luminance=mix(0.23,0.93,sun)*mix(0.09,1.0,sky)*(0.96-0.08*storm);
    let light=vec3<f32>(0.77,0.84,0.91)*luminance
        +vec3<f32>(0.20,0.12,0.06)*block*block;
    let alpha=clamp(input.color.a*mix(0.77,1.0,edge_r)*near_fade*distance_fade
        *depth_weight*gust_weight*contrast*(0.94+0.22*storm)*precipitation_amount,0.0,0.77);
    return vec4<f32>(light*input.color.rgb,alpha);
}
