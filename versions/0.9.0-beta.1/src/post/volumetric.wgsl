// Ultra Weather 0.5.3: local geometry-bounded shafts. Broad bright-air haze belongs to aerial().
// Render in quarter-resolution or half-resolution target. RGB is premultiplied
// linear radiance; A is 1-transmittance. Composite once in linear scene space.
override haze: f32 = 0.45;
override valley_mist: f32 = 0.9;

// Height profile is world-anchored, not a view/fog plane. Broad, soft lower-air
// scattering is merely denser in humid lowlands. Avoid filling caves or sky.
fn volume_density(wp: vec3<f32>, storm: f32) -> f32 {
    let c = climate(wp.xz);
    let humid = humidity(c);
    let height = 1.0-smoothstep(fog_ceiling+9.0,fog_ceiling+61.0,wp.y);
    let above_deep = smoothstep(fog_ceiling-47.0,fog_ceiling-21.0,wp.y);
    let lowland = height*above_deep;
    let clamped_dry=1.0-0.72*dry_climate();
    let base = (0.00016+0.00039*haze)*(0.76+0.24*c.g);
    // The fine field modulates *density*, never sunlight. Lit shafts still
    // originate only from shadow-map visibility; a solid roof blocks them.
    let drift_air=weather_drift()*0.11;
    let density_field=field(vec3<f32>((wp.x-drift_air.x)*0.043,wp.y*0.026,(wp.z-drift_air.y)*0.043));
    let pockets=mix(0.48,1.55,smoothstep(0.19,0.80,density_field.g));
    let humid_near = 0.00195*humid*lowland*valley_mist*clamped_dry*pockets;
    let rain_air = 0.00090*storm*humid*height;
    // Thin even in a thick weather front: existing broad weather mist is
    // handled by its own atmospheric stage, not re-added at full strength here.
    return max(0.0,base+humid_near+rain_air);
}

// Relative HG phase, normalized against isotropic in-scattering. Capped to
// avoid glowing white sun discs or a screen-wide overpowering halo.
fn volume_phase(mu: f32) -> f32 {
    let g=0.64;
    let denominator=pow(max(0.11,1.0+g*g-2.0*g*mu),1.5);
    return clamp((1.0-g*g)/denominator,0.17,3.35);
}

fn volume_shadow(p: vec3<f32>) -> f32 {
    if frame.has_shadow==0u || frame.shadow_resolution<1.0 || frame.shadow_distance<=0.0 {return 0.0;}
    let position=shadow_position(p);
    if any(position<vec3<f32>(0.0)) || any(position>vec3<f32>(1.0)) {return 0.0;}
    // The bounded caster field ends softly; never assume the unavailable area
    // is lit. Sampling compare uses the engine's bilinear 2x2 PCF.
    let texel=1.0/frame.shadow_resolution;
    let border=min(position.xy,vec2<f32>(1.0)-position.xy);
    let edge=smoothstep(texel*2.0,texel*9.0,min(border.x,border.y));
    let m=frame.shadow_view_proj;
    let zscale=length(vec3<f32>(m[0].z,m[1].z,m[2].z));
    let bias=max(0.00004,zscale*0.025);
    var lit=textureSampleCompareLevel(shadow_map,shadow_sampler,position.xy,position.z-bias);
    if summit_quality>=3u {
        let delta=vec2<f32>(texel*0.85,-texel*0.61);
        let a=textureSampleCompareLevel(shadow_map,shadow_sampler,position.xy+delta,position.z-bias);
        let b=textureSampleCompareLevel(shadow_map,shadow_sampler,position.xy-delta,position.z-bias);
        lit=(lit*2.0+a+b)*0.25;
    }
    return clamp(lit,0.0,1.0)*edge;
}

// One extra true shadow comparison at a point adjacent across the sunlight.
// Do not create a shaft at the map boundary: an unavailable neighbor carries
// the center's visibility. This measures local shadow contrast, not a
// screen radial mask or a texture-painted light.
fn volume_neighbor(p:vec3<f32>,fallback:f32)->f32 {
    let s=shadow_position(p);
    let e=1.0/frame.shadow_resolution;
    if any(s.xy<vec2<f32>(e*7.0)) || any(s.xy>vec2<f32>(1.0-e*7.0)) ||
       s.z<=0.0 || s.z>=1.0 {return fallback;}
    let m=frame.shadow_view_proj;
    let zscale=length(vec3<f32>(m[0].z,m[1].z,m[2].z));
    let bias=max(0.00004,zscale*0.025);
    return clamp(textureSampleCompareLevel(shadow_map,shadow_sampler,s.xy,s.z-bias),0.0,1.0);
}
// Underwater shafts use the existing quarter-resolution volume target.
// More integration strata + depth-aware reconstruction, no screen-space
// noise columns. The outdoor shader below is byte-for-byte unchanged.
override water_clarity:f32=0.5;
override water_waves:bool=true;
fn underwater_volume(input:PostInput)->vec4<f32> {
    let neutral=vec4<f32>(0.0);
    if summit_quality<2u || frame.eye_in!=1u || frame.has_shadow==0u ||
       water_optics<=0.001 || god_rays<=0.001 || input.depth<=0.0 ||
       frame.blindness>0.001 || frame.darkness>0.001 || frame.sun_direction.y<0.075 ||
       storm_strength()>0.84 {return neutral;}
    let sky_strength=daylight()*smoothstep(0.02,0.82,max(frame.eye_light.y,frame.eye_light_smooth.y));
    if sky_strength<0.04 {return neutral;}
    let endpoint=view_position(input.uv,input.depth);
    let path=min(length(endpoint),22.0);
    if path<=0.15 {return neutral;}
    let ray=aquatic_unit(endpoint);
    let refracted_sun=-refract(-frame.sun_direction,vec3<f32>(0.0,1.0,0.0),WATER_ETA);
    let mu=clamp(dot(ray,refracted_sun),-1.0,1.0);
    let phase=clamp(0.76/pow(max(0.30,1.24-0.98*mu),1.5),0.26,1.70);
    let sigma=underwater_sigma(water_clarity);
    let count=select(select(10,18,summit_quality>=3u),26,summit_quality>=4u);
    let step=path/f32(count);
    let integral=vec3<f32>(1.0)-exp(-sigma*step);
    let sun=linear_color(direct_light())*cloud_transmission(vec3<f32>(0.0));
    var sum=vec3<f32>(0.0);
    // Deterministic sub-stratum offsets, not temporally flickering noise.
    let strata=0.45+0.10*ign(input.pixel);
    for(var i=0;i<count;i++){
        let t=(f32(i)+strata)*step;
        let probe=aquatic_sun_probe_filtered(ray*t,vec3<f32>(0.0),1.9);
        if probe.visibility<=0.005 {continue;}
        var focus=1.0;
        if water_waves {focus=aquatic_focus(probe.entry,probe.depth,max(0.27,step*0.13));}
        let solar=underwater_transmission(probe.depth/max(0.35,refracted_sun.y),water_clarity);
        let intensity=probe.visibility*phase*min(god_rays,1.25)*sky_strength*(1.0-0.80*storm_strength());
        let source=sun*solar*vec3<f32>(0.205,0.252,0.264)*intensity*mix(0.76,1.0,clamp(focus-0.45,0.0,1.0));
        sum+=exp(-sigma*t)*integral*source;
    }
    return vec4<f32>(min(sum,vec3<f32>(0.090,0.124,0.147)),0.0);
}

// R23k broad coplanar actual lava sea, independent of R23j material/GI.
// Quarter-resolution existing volume target. No new bindings, no UV change.
// Coverage is permission, not a screen fog; actual ray/height/source checks.
override nether_sea_optics:f32=0.0;
struct SeaLavaHit {pos:vec3<f32>, power:vec3<f32>, valid:bool,}
struct SeaPlane {y:f32, confidence:f32,}
fn sea_cell(uv:vec2<f32>,dims:vec2<i32>)->vec2<i32>{
    return clamp(vec2<i32>(uv*vec2<f32>(dims)),vec2<i32>(0),dims-vec2<i32>(1));
}
fn sea_uv(cell:vec2<i32>,dims:vec2<i32>)->vec2<f32>{
    return (vec2<f32>(cell)+vec2<f32>(0.5))/vec2<f32>(dims);
}
fn sea_hit(uv:vec2<f32>,dims:vec2<i32>)->SeaLavaHit{
    let empty=SeaLavaHit(vec3<f32>(0.0),vec3<f32>(0.0),false);
    if any(uv<=vec2<f32>(0.003)) || any(uv>=vec2<f32>(0.997)){return empty;}
    let xy=sea_cell(uv,dims);
    let surf=surface_at(xy);
    // Exact lava native marker and upward horizontal surface, not lavafall.
    if !surf.present || surf.data>=-0.8 || surf.normal.y<0.90{return empty;}
    let z=textureLoad(opaque_depth,xy,0);
    let sd=textureLoad(scene_depth,xy,0);
    if z<=0.0 || sd<=0.0 || abs(z-sd)/max(0.000001,max(z,sd))>=0.012{return empty;}
    let actual=max(textureLoad(opaque_color,xy,0).rgb,vec3<f32>(0.0));
    let shown=max(textureLoad(scene_color,xy,0).rgb,vec3<f32>(0.0));
    if length(display_color(actual)-display_color(shown))>=0.045 || actual.r<=0.025{return empty;}
    let p=view_position(sea_uv(xy,dims),z);
    let e=vec3<f32>(actual.r,min(actual.g,actual.r*0.60),min(actual.b,actual.r*0.22));
    return SeaLavaHit(p,min(e,vec3<f32>(2.2,1.32,0.48)),true);
}
fn sea_plane(dims:vec2<i32>)->SeaPlane{
    var count=0u;var covered_rows=0u;var left_hits=0u;var right_hits=0u;
    var total_y=0.0;var min_y=10000.0;var max_y=-10000.0;
    // Broad two-row left/right coverage at one actual world elevation.
    for(var j=0u;j<3u;j+=1u){
        var row_count=0u;
        for(var i=0u;i<5u;i+=1u){
            let uv=vec2<f32>(0.10+f32(i)*0.20,0.64+f32(j)*0.14);
            let hit=sea_hit(uv,dims);
            if !hit.valid || hit.pos.y> -2.0 || hit.pos.y< -31.0 || length(hit.pos)>105.0{continue;}
            count+=1u;row_count+=1u;
            if i<2u{left_hits+=1u;}
            if i>2u{right_hits+=1u;}
            total_y+=hit.pos.y;
            min_y=min(min_y,hit.pos.y);max_y=max(max_y,hit.pos.y);
        }
        if row_count>=2u{covered_rows+=1u;}
    }
    if count<6u || covered_rows<2u || left_hits<1u || right_hits<1u || max_y-min_y>1.12{
        return SeaPlane(0.0,0.0);
    }
    return SeaPlane(total_y/f32(count),smoothstep(5.0,9.0,f32(count)));
}
fn sea_project(p:vec3<f32>)->vec3<f32>{
    let clip=frame.projection*frame.view*vec4<f32>(p,1.0);
    if clip.w<=0.001{return vec3<f32>(-1.0);}
    let ndc=clip.xyz/clip.w;
    return vec3<f32>(ndc.xy*vec2<f32>(0.5,-0.5)+0.5,ndc.z);
}
// R23m smooth only the R23k real-source volume. No mask expansion into
// unowned terrain, no screen-space blur of the scene. Weighted local
// projected floor probes, world-space finite volume and depth clipping.
fn sea_open_column_weight(source:vec3<f32>,air:vec3<f32>,dims:vec2<i32>)->f32{
    let center=mix(source,air,0.53);
    let uv=sea_project(center);
    if uv.z<=0.0 || uv.z>1.0 || any(uv.xy<=vec2<f32>(0.004)) || any(uv.xy>=vec2<f32>(0.996)){return 0.0;}
    let xy=sea_cell(uv.xy,dims);
    let z=textureLoad(opaque_depth,xy,0);
    if z<=0.0{return 0.0;}
    let hit=view_position(sea_uv(xy,dims),z);
    let margin=length(hit)-length(center);
    // A visible closer wall always rejects. Feather only in the small
    // uncertain depth interval, not by blending background colour.
    let feather=min(0.65,0.20+0.005*length(center));
    return smoothstep(-feather,feather*0.33,margin);
}
struct SeaSupport {power:vec3<f32>,coverage:f32,}
fn sea_support(air:vec3<f32>,plane:SeaPlane,dims:vec2<i32>)->SeaSupport{
    let floor_pos=vec3<f32>(air.x,plane.y,air.z);
    let h=air.y-plane.y;
    // Fixed footprint in world XZ, with gently expanding cone as the
    // air sample rises. Every tap must own a real horizontal lava texel.
    let radius=clamp(0.68+h*0.17+length(floor_pos)*0.013,0.80,3.25);
    let offsets=array<vec2<f32>,5>(vec2<f32>(0.0),vec2<f32>(1.0,0.0),
        vec2<f32>(-1.0,0.0),vec2<f32>(0.0,1.0),vec2<f32>(0.0,-1.0));
    var total=0.0;var sum=vec3<f32>(0.0);
    for(var i=0u;i<5u;i+=1u){
        let probe=floor_pos+vec3<f32>(offsets[i].x,0.0,offsets[i].y)*radius;
        let projected=sea_project(probe);
        if projected.z<=0.0 || projected.z>1.0{continue;}
        let hit=sea_hit(projected.xy,dims);
        if !hit.valid{continue;}
        let height_weight=1.0-smoothstep(0.55,1.18,abs(hit.pos.y-plane.y));
        let tolerance=min(2.0,0.48+0.018*length(probe));
        let position_weight=1.0-smoothstep(tolerance*0.45,tolerance,length(hit.pos-probe));
        if height_weight*position_weight<=0.001{continue;}
        let visible=sea_open_column_weight(hit.pos,air,dims);
        // Normalize by fixed support, not by the valid count: a lone
        // pixel near an occlusion edge cannot carry full-intensity fog.
        let w=select(0.15,0.40,i==0u)*height_weight*position_weight*visible;
        total+=w;sum+=hit.power*w;
    }
    // Conditional mean colour; extinction scales by true unnormalized
    // coverage. With no observed source, both exact zero.
    if total<=0.00001{return SeaSupport(vec3<f32>(0.0),0.0);}
    return SeaSupport(sum/max(total,0.00001),clamp(total,0.0,1.0));
}
fn sea_volume(input:PostInput,plane:SeaPlane,dims:vec2<i32>)->vec4<f32>{
    let neutral=vec4<f32>(0.0);
    if plane.confidence<=0.0 || input.depth<=0.0{return neutral;}
    let endpoint=view_position(input.uv,input.depth);
    let dist=length(endpoint);
    if dist<1.0{return neutral;}
    let ray=endpoint/max(dist,0.0001);
    // Integrate only the intersection with a finite vertical hot-air
    // slab, rather than wasting fixed strata on air above and below it.
    let path=min(dist-0.10,96.0);
    let base_height=-plane.y;
    var enter=0.10;var leave=path;
    if abs(ray.y)>0.0001{
        let a=(0.12-base_height)/ray.y;
        let b=(16.0-base_height)/ray.y;
        enter=max(enter,min(a,b));leave=min(leave,max(a,b));
    }else if base_height<0.12 || base_height>16.0{return neutral;}
    let span=leave-enter;
    if span<=0.05{return neutral;}
    // Bound work and thickness, still more coherent than isolated fixed
    // point queries across the whole 96-block path.
    let max_strata=select(12u,18u,summit_quality>=3u);
    let strata=clamp(u32(ceil(span/4.0)),8u,max_strata);
    let ds=span/f32(strata);
    var tr=1.0;var light_sum=vec3<f32>(0.0);
    for(var i=0u;i<strata;i+=1u){
        let along=enter+(f32(i)+0.5)*ds;
        let air=ray*along;
        let height=air.y-plane.y;
        if height<0.12 || height>16.0{continue;}
        let support=sea_support(air,plane,dims);
        if support.coverage<=0.00001{continue;}
        let wp=frame.camera_position+air;
        let turbulence=field(vec3<f32>(wp.x*0.055,wp.y*0.095,wp.z*0.055));
        let pockets=mix(0.83,1.17,smoothstep(0.22,0.78,turbulence.g));
        let rho=(0.046*exp(-height/3.6)+0.010*exp(-height/9.0))*
            (1.0-smoothstep(11.0,16.0,height))*pockets*support.coverage;
        let alpha=1.0-exp(-rho*ds*plane.confidence*clamp(nether_sea_optics,0.0,1.0));
        // Only sea light is spectrally restrained. Keep orange/amber heat,
        // less neon red; the approved forest's radiance is untouched.
        let power=support.power*vec3<f32>(1.75,1.37,0.92);
        light_sum+=tr*alpha*power;tr*=1.0-alpha;
    }
    let extinction=1.0-tr;
    let cap=min(1.0,0.24/max(extinction,0.00001));
    let scatter=light_sum*cap;
    let peak=max(scatter.r,max(scatter.g,scatter.b));
    let energy=min(1.0,0.23/max(peak,0.00001));
    return vec4<f32>(scatter*energy,extinction*cap*energy);
}

fn post(input: PostInput) -> vec4<f32> {
    if nether_sea_optics>0.0 && frame.dimension==-1 && summit_quality>=2u &&
       frame.eye_in==0u && frame.in_water<=0.001 && frame.in_lava<=0.001 &&
       frame.blindness<0.001 && frame.darkness<0.001 && frame.night_vision<0.001 {
        let sea_dims=vec2<i32>(textureDimensions(opaque_depth));
        if all(sea_dims>vec2<i32>(1)) && all(vec2<i32>(textureDimensions(scene_depth))==sea_dims) &&
           all(vec2<i32>(textureDimensions(opaque_color))==sea_dims) &&
           all(vec2<i32>(textureDimensions(scene_color))==sea_dims) {
            let basin=sea_plane(sea_dims);
            if basin.confidence>0.0 {return sea_volume(input,basin,sea_dims);}
        }
    }

    if frame.eye_in==1u {return underwater_volume(input);}
    let neutral=vec4<f32>(0.0);
    // Do not paint shafts on the sky. Surface depth is the actual world depth;
    // depth zero is background, so it passes through unchanged.
    if summit_quality==0u || !clear_air() || input.depth<=0.0 || god_rays<=0.001 ||
        volume_reach<=0.001 || frame.sun_direction.y<0.012 || frame.has_shadow==0u || frame.shadow_resolution<1.0 {return neutral;}
    // Keep cave darkness. Under an open canopy a moderate sky light value
    // still admits narrow shafts created by the geometry shadow map.
    let sky_eye=max(frame.eye_light_smooth.y,frame.eye_light.y);
    let full_size=vec2<f32>(textureDimensions(scene_depth));
    let hit=surface_at(vec2<i32>(clamp(input.uv*full_size,vec2<f32>(0.0),full_size-vec2<f32>(1.0))));
    // An actual exposed surface visible through an opening can admit light
    // even if the camera is under the canopy. Never brighten a closed cave.
    let hit_open=select(0.0,hit.smoothness,hit.present);
    let exposure_gate=max(smoothstep(0.05,0.57,sky_eye),0.45*smoothstep(0.23,0.92,hit_open));
    if exposure_gate<0.007 {return neutral;}

    let endpoint=view_position(input.uv,input.depth);
    // Obtain finite optical origin to remain consistent with depth while view
    // bob/projection translation are active. Orthographic fallback is zero.
    let h=frame.projection_inverse[2];
    var origin=vec3<f32>(0.0);
    if abs(h.w)>0.00001 {
        origin=(frame.view_inverse*vec4<f32>(h.xyz/h.w,0.0)).xyz;
    }
    let delta=endpoint-origin;
    let distance=length(delta);
    if distance<2.2 {return neutral;}
    let ray=delta/max(distance,0.0001);
    let shadowed=frame.has_shadow!=0u && frame.shadow_distance>1.0;
    let reach=select(min(volume_reach,28.0),min(volume_reach,frame.shadow_distance*0.94),shadowed);
    let start=1.0;
    let stop=min(distance-0.15,reach);
    let span=stop-start;
    if span<=0.1 {return neutral;}

    var n=7u;
    if summit_quality==2u {n=12u;}
    if summit_quality>=3u {n=18u;}
    if summit_quality>=4u {n=26u;}
    let step_size=span/f32(n);
    let storm=storm_strength();
    let mu=clamp(dot(ray,frame.sun_direction),-1.0,1.0);
    let phase=volume_phase(mu);
    // Shared direct light is authored in display space; convert exactly once.
    let direct=linear_color(direct_light());
    // Two actual projected cloud transmittance samples anchored in the world;
    // interpolate between them along the near volume rather than shining
    // through a cloud just because the camera itself is clear.
    let cloud_near=cloud_transmission(origin+ray*start);
    let cloud_far=cloud_transmission(origin+ray*stop);
    let scattering_tint=mix(vec3<f32>(0.43,0.55,0.71),vec3<f32>(0.54,0.64,0.73),storm);
    let ambient=max(frame.sky_color,vec3<f32>(0.015))*scattering_tint*0.072;
    let low=sun_low();
    // Greater contrast in the genuine illuminated pockets beneath branches.
    // The brightness cap later is luminance-preserving, not white clipping.
    let direct_scale=mix(2.25,3.25,low)*phase*daylight()*(1.0-0.70*storm);
    let transverse=vec3<f32>(-frame.sun_direction.z,0.0,frame.sun_direction.x);
    var across=vec3<f32>(1.0,0.0,0.0);
    if dot(transverse,transverse)>0.0001 {across=normalize(transverse);}
    let lifted=normalize(cross(across,frame.sun_direction));
    let near_gate=smoothstep(2.2,8.0,distance);
    let gate=exposure_gate*near_gate*min(god_rays,1.5);

    var transmittance=1.0;
    var radiance=vec3<f32>(0.0);
    var beam_measure=0.0;
    var optical_weight=0.0;
    // Very small fixed spatial dither breaks stratum banding without a moving
    // time-dependent screen noise pattern (no history required).
    let strata=0.5+0.34*(ign(input.pixel)-0.5);
    for (var i=0u;i<n;i+=1u) {
        let t=start+(f32(i)+strata)*step_size;
        let relative=origin+ray*t;
        let wp=frame.camera_position+relative;
        let density=volume_density(wp,storm)*gate*select(0.42,1.0,shadowed);
        if density<0.00001 {continue;}
        let visibility=volume_shadow(relative);
        // Each sample integrates real extinction and in-scatter using a
        // Beer-Lambert step. Shadowed ambient remains much weaker than shafts.
        let alpha=1.0-exp(-density*step_size);
        let cloud=mix(cloud_near,cloud_far,clamp((t-start)/max(span,0.001),0.0,1.0));
        // An open atmosphere is illuminated broadly; aerial() already
        // models that distant light. Emphasize a beam only where the actual
        // shadow field contains a lit gap beside a darker blocker.
        let spacing=mix(0.65,1.75,smoothstep(9.0,65.0,t));
        var axis=across;
        if i%2u==1u {axis=normalize(across*0.82+lifted*0.57);}
        let a=volume_neighbor(relative+axis*spacing,visibility);
        var adjacent=a;
        if summit_quality>=3u {
            let b=volume_neighbor(relative-axis*spacing,visibility);
            adjacent=(a+b)*0.5;
        }
        let contrast=smoothstep(0.035,0.38,max(0.0,visibility-adjacent));
        let localized=visibility*cloud*contrast;
        // Keep only a little ordinary clear-light scatter, never a blanket
        // sun-colored overlay on the whole dark canopy.
        // Stronger only on locally shadow-contrast-supported sunlit gaps,
        // not the ordinary illuminated air. Keep the 0.5.3 canopy veil fix.
        let low_sun_bonus=0.52*low*smoothstep(0.12,0.56,contrast);
        let direct_visibility=visibility*cloud*0.042+localized*(0.958+low_sun_bonus);
        let source=ambient+direct*direct_scale*direct_visibility;
        let w=transmittance*alpha;
        radiance+=source*w;
        optical_weight+=w;
        beam_measure+=localized*w;
        transmittance*=1.0-alpha;
        if transmittance<0.54 {break;}
    }
    // Budget a near-field contribution only: broad valley/rain atmosphere is
    // handled elsewhere. As extinction is limited, scale RGB with alpha to
    // retain consistent radiometric balance instead of independently clipping.
    let extinction=clamp(1.0-transmittance,0.0,1.0);
    // Broad distance fog belongs to aerial(); local volume has a bounded
    // contribution. Preserve the hue of bright shafts and prevent a bright
    // low sun from painting distant treetops as white silhouettes.
    let local=1.0-smoothstep(28.0,90.0,distance);
    let max_extinction=mix(0.027,0.047,local);
    let weight=min(1.0,max_extinction/max(extinction,0.0001));
    var scatter=max(radiance*weight,vec3<f32>(0.0));
    let mean_beam=beam_measure/max(optical_weight,0.0001);
    let shaft_support=smoothstep(0.012,0.28,mean_beam);
    let genuine_shaft=smoothstep(0.08,0.34,mean_beam);
    let max_luma=(mix(0.0048,0.052,shaft_support)+0.023*low*genuine_shaft*genuine_shaft)*mix(0.60,1.0,local);
    scatter*=min(1.0,max_luma/max(luminance(scatter),0.0001));
    return vec4<f32>(scatter,extinction*weight);
}

