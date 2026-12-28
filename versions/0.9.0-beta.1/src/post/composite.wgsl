// The last pass, at full size: the picture with its glow and sun rays, exposure that follows
// how much light reaches the eye, a gentle filmic curve, the colour grade and a vignette.
override detail_strength: f32 = 0.4;
override distant_softness: f32 = 0.0;
override bloom: f32 = 0.065;
override bloom_wide: f32 = 0.0;
override exposure: f32 = 0.91;
override contrast: f32 = 0.025;
override saturation: f32 = 0.88;
override vignette: f32 = 0.0;
override haze: f32 = 0.30;
override distance_atmosphere: f32 = 0.0;
override distance_sky_scatter: f32 = 0.0;
override relight_entities: bool = true;

// Horizon's material stage lights terrain only: mobs, block entities and particles keep
// vanilla's light, as bright in a tree's shade as in the sun, and stand out against Daybreak's
// shaded terrain. Here they get the sun's shadow and the sky's blue in the shade, by the same
// shadow map. Terrain marks itself (`set_surface` in material.wgsl); water lies on the
// mirrored plane and is left alone, as are bright pixels (flames, glowing eyes).
fn relight(c: vec3<f32>, uv: vec2<f32>, depth: f32) -> vec3<f32> {
    if !relight_entities || depth <= 0.0 || !mountains() || frame.has_shadow == 0u {
        return c;
    }
    // Indoors, vanilla's own light already darkens what is out of the sky; don't twice.
    let weight = daylight() * smoothstep(0.3, 0.8, frame.eye_light_smooth.y)
        * smoothstep(0.0, 0.1, frame.light_direction.y) * (1.0 - frame.rain * 0.8);
    if weight <= 0.0 || luminance(c) > 0.85 {
        return c;
    }
    if surface_at(vec2<i32>(uv * frame.resolution)).present {
        return c;
    }
    let p = view_position(uv, depth);
    let dist = length(p);
    if dist > frame.shadow_distance {
        return c;
    }
    if frame.has_reflection == 1u && abs(p.y + frame.camera_position.y - frame.water_plane) < 0.15 {
        return c;
    }
    // Pushed a little toward the light so a mob doesn't shadow its own sunlit side.
    let s = shadow_position(p + frame.light_direction * 0.2);
    if any(s.xy <= vec2<f32>(0.0)) || any(s.xy >= vec2<f32>(1.0)) {
        return c;
    }
    let m = frame.shadow_view_proj;
    let z = s.z - length(vec3<f32>(m[0].z, m[1].z, m[2].z)) * 0.15;
    let texel = 1.0 / frame.shadow_resolution;
    var lit = 0.0;
    for (var i = 0; i < 4; i++) {
        let o = vec2<f32>(f32(i & 1), f32(i >> 1u)) * 2.0 - 1.0;
        lit += textureSampleCompareLevel(shadow_map, shadow_sampler, s.xy + o * texel, z);
    }
    lit = mix(lit * 0.25, 1.0, smoothstep(0.85, 1.0, dist / frame.shadow_distance));
    // In the sun a touch of its warmth, in the shade the sky's blue at the shade's brightness.
    let sun = direct_light();
    let warm = mix(vec3<f32>(1.0), sun / max(luminance(sun), 0.01), 0.25);
    let sky = mix(display_color(frame.sky_color), vec3<f32>(0.9, 0.95, 1.0), 0.3);
    let shade = sky / max(luminance(sky), 0.01) * 0.67;
    return c * mix(vec3<f32>(1.0), mix(shade, warm, lit), weight);
}

override contact_shade: f32 = 0.52;
override valley_mist: f32 = 0.9;
override mist_height: f32 = 155.0;

// Screen-space contact occlusion. Reject far surfaces across silhouettes.
fn contact(uv: vec2<f32>, p: vec3<f32>, dist: f32, ownership:f32) -> f32 {
    if summit_quality == 0u || contact_shade <= 0.0 || dist > 68.0 { return 1.0; }
    let taps=select(select(3,6,summit_quality==2u),select(9,12,summit_quality>=4u),summit_quality>=3u);
    let old_radius = clamp(0.78 / max(dist,0.5),0.002,0.072);
    let aspect = vec2<f32>(frame.resolution.y/frame.resolution.x,1.0);
    let ray = p / max(dist,0.01);
    let surf = surface_at(vec2<i32>(uv*frame.resolution));
    let facing = select(-ray, surf.normal, surf.present);
    // Existing contact budget, more local on true solid receivers. At
    // disabled or uncertain ownership the original exact sampling stays.
    let local=select(0.0,clamp(contact_shadow_refine,0.0,1.0)*
        (1.0-smoothstep(16.0,40.0,dist)),
        frame.eye_in==0u && ownership>=0.96 && surf.present && surf.data>=0.055 &&
        dot(surf.normal,surf.normal)>0.5);
    let radius=mix(old_radius,old_radius*0.80,local);
    let border = min(uv, 1.0-uv);
    var ao = 0.0;
    for(var i=0;i<taps;i++) {
        let a = f32(i) * 2.399963;
        let step_uv = vec2<f32>(cos(a),sin(a))*aspect*radius*((f32(i)+0.5)/f32(taps));
        let coord = clamp(uv+step_uv,vec2<f32>(0.001),vec2<f32>(0.999));
        let z = depth_at(coord);
        if z>0.0 {
            if local>0.001 {
                // A foreground depth-only sample may belong to translucent
                // or unmarked geometry. Reject unsupported layers rather
                // than cast an opaque-looking contact through them.
                let full=vec2<i32>(textureDimensions(opaque_depth));
                let q=clamp(vec2<i32>(coord*vec2<f32>(full)),vec2<i32>(0),full-vec2<i32>(1));
                let sampled=surface_at(q);
                let oz=textureLoad(opaque_depth,q,0);
                if !sampled.present || sampled.data<0.0 || oz<=0.0 ||
                    abs(oz-z)/max(0.000001,max(oz,z))>0.002 {continue;}
            }
            let delta = view_position(coord,z) - p;
            let r = length(delta);
            let diff = dot(delta,facing);
            let angular=max(0.0,(diff-0.021)/max(0.05,r)-0.27);
            let old_range=1.0-smoothstep(0.3,1.65,r);
            let local_range=(1.0-smoothstep(0.19,0.88,r))*1.14;
            ao += angular*mix(old_range,local_range,local);
        }
    }
    return 1.0 - min(0.38,ao*(1.33/f32(taps))) * contact_shade * (1.0-smoothstep(36.0,68.0,dist))
        * smoothstep(0.0,0.06,min(border.x,border.y));
}
fn mist_at(world: vec3<f32>, top: f32) -> f32 {
    let xz = (world.xz - drift()*0.14)/440.0;
    let bank = field(vec3<f32>(xz.x,world.y*0.0022,xz.y));
    let ceiling = top + (bank.r-0.5)*38.0 + (bank.b-0.5)*11.0;
    let height = 1.0-smoothstep(ceiling-18.0,ceiling+15.0,world.y);
    return height * (0.32+1.05*bank.g);
}
fn aerial(c: vec3<f32>, uv: vec2<f32>, depth: f32, ownership:f32, rt_ao:f32) -> vec3<f32> {
    if depth<=0.0 || frame.eye_in!=0u || !mountains() || frame.blindness>0.0 || frame.darkness>0.0 { return c; }
    let p = view_position(uv,depth);
    let dist = length(p);
    let ray = p/max(0.01,dist);
    let day = daylight();
    let mu = max(dot(ray,frame.sun_direction),0.0);
    let screen_contact=contact(uv,p,dist,ownership);
    var contact_factor=screen_contact;
    if contact_shadow_refine>0.0 && ownership>=0.96 && rt_ao>0.0 {
        // GI already applied its attenuation in linear light. Convert this
        // known amount to the current display space before retaining only
        // the strongest remaining contact. Indirect light and true shadow
        // visibility remain as before; no second GI lookup or AO pass.
        let applied=1.0-pow(max(0.001,1.0-rt_ao),1.0/2.2);
        let desired=max(1.0-screen_contact,applied);
        let remaining=clamp((1.0-desired)/max(0.001,1.0-applied),0.0,1.0);
        contact_factor=mix(screen_contact,remaining,smoothstep(0.0,0.25,contact_shadow_refine));
    }
    let base = c*contact_factor;
    let wp = frame.camera_position+p;
    let floor_level = select(mist_height,76.0+(mist_height-155.0)*0.6,frame.dimension==0);
    var mist = 0.0;
    if valley_mist>0.0 && dist>32.0 && min(wp.y,frame.camera_position.y)<floor_level+40.0 && max(wp.y,frame.camera_position.y)>45.0 {
        let count = select(select(1,2,summit_quality>0u),select(3,5,summit_quality>=3u),summit_quality>=2u);
        for(var i=0;i<count;i++) {
            let t = (f32(i)+0.54)/f32(count);
            mist += mist_at(frame.camera_position+p*t,floor_level);
        }
        // Looking down over the valley shows the deepest part of the bank.
        // Inside it keep the horizontal sight line clear and never fog caves.
        let elevation = smoothstep(floor_level-9.0,floor_level+30.0,frame.camera_position.y);
        let layer = 0.21 + 0.57*elevation + 0.22*smoothstep(0.04,0.29,-ray.y);
        mist *= valley_mist*layer*smoothstep(32.0,116.0,dist)/f32(count)*(1.0-smoothstep(0.04,0.55,storm_strength()))*(1.0-dry_climate());
    }
    // Ordinary aerial perspective begins behind the foreground; storm and
    // dust have their own depth-integrated weather pass. The earlier double
    // haze flattened terrain and lifted distant silhouettes excessively.
    let path=max(0.0,dist-25.0);
    let storm=storm_strength();
    let density=haze*0.00095*(1.0-0.54*storm)+mist*0.00275;
    let raw_extinction=(1.0-exp(-density*path))*mix(0.59,0.74,day);
    var extinction=raw_extinction;
    // Native material fog has already mixed the terrain with clear-sky
    // radiance. Reduce only this second composite veil in the overlap
    // region; preserve foreground and the extreme native clip/fade.
    // SurfaceData.smoothness stores actual material sky_open in this pack.
    var sky_scatter_gate=0.0;
    if (distance_atmosphere>0.0 || (distance_sky_scatter>0.0 && dist>72.0)) &&
        ownership>=0.96 && frame.in_water<=0.001 && frame.in_lava<=0.001 {
        let fog_amount=vanilla_fog(p);
        let overlap=smoothstep(0.08,0.30,fog_amount)*
            (1.0-smoothstep(0.65,0.86,fog_amount));
        if overlap>0.001 || (distance_sky_scatter>0.0 && dist>72.0 && fog_amount<0.86) {
            let size=vec2<i32>(textureDimensions(scene_depth));
            let xy=clamp(vec2<i32>(uv*vec2<f32>(size)),vec2<i32>(0),size-vec2<i32>(1));
            let surf=surface_at(xy);
            if surf.present && surf.data>=0.0 {
                let outdoor=smoothstep(0.025,0.30,surf.smoothness);
                let clear_weather=1.0-smoothstep(0.22,0.75,storm);
                let correction=clamp(distance_atmosphere,0.0,1.0)*
                    overlap*outdoor*clear_weather*0.72;
                extinction=raw_extinction*(1.0-correction);
                if distance_sky_scatter>0.0 {
                    let distance_gate=smoothstep(72.0,160.0,dist)*
                        (1.0-smoothstep(0.64,0.86,fog_amount));
                    let daylight_gate=smoothstep(-0.20,0.06,frame.sun_direction.y);
                    // Integrate a bounded height profile along the path:
                    // more aerial scattering at valley altitude than looking
                    // down from high above the land. No cave/roof veil.
                    let height_gate=1.0-0.70*smoothstep(floor_level+35.0,
                        floor_level+180.0,0.5*(wp.y+frame.camera_position.y));
                    sky_scatter_gate=clamp(distance_sky_scatter,0.0,1.0)*
                        distance_gate*outdoor*clear_weather*daylight_gate*height_gate;
                }
            }
        }
    }
    let daylight_sky=display_color(max(frame.sky_color,vec3<f32>(0.001)));
    let blue=mix(vec3<f32>(0.28,0.40,0.55),daylight_sky*0.67,0.40);
    let dusk=sun_low()*smoothstep(-0.19,0.01,frame.sun_direction.y);
    let day_veil=mix(blue,vec3<f32>(0.40,0.38,0.42),dusk*0.58);
    let veil=mix(vec3<f32>(0.065,0.12,0.22),day_veil,day);
    let opal=vec3<f32>(0.061,0.057,0.046)*min(1.0,mist)*day;
    let warm=(0.035*day+0.14*dusk)*pow(mu,7.0);
    let dispersed=veil+opal+warm*vec3<f32>(1.0,0.60,0.31);
    let band=summit_band(ray);
    var air=mix(dispersed,band,smoothstep(0.91,1.10,dist/max(48.0,frame.render_distance))*0.78);
    if sky_scatter_gate>0.001 {
        // The existing spectral sky radiance already uses real solar angle
        // and regional cloud state. Reuse it instead of another texture read
        // or a grey overlay. Limit colour and added optical depth.
        let sky_delta=clamp(band-air,vec3<f32>(-0.16),vec3<f32>(0.16));
        air+=sky_delta*(0.67*sky_scatter_gate);
        extinction+=min(0.035,(1.0-extinction)*0.035)*sky_scatter_gate;
    }
    let local=display_color(mix(linear_color(base),linear_color(max(air,vec3<f32>(0.0))),extinction));
    // Full sky-image mixing over solid terrain produced a fragmented bright
    // fringe on distant crowns in native 0.6.0. Limit the final horizon fade
    // to the extreme far clip, using air radiance instead of replacing
    // pieces of mountain with separately sampled cloud imagery.
    let far_amount = vanilla_fog(p);
    if far_amount>0.86 && ray.y>0.0 {
        let edge = smoothstep(0.86,0.995,far_amount)*smoothstep(0.0,0.065,ray.y)*0.30;
        let bg = summit_band(ray);
        return mix(local,bg,edge);
    }
    return local;
}

// Camera shutter. Reproject opaque geometry in camera-relative coordinates.
// The sky has only angular velocity. Never accumulate an old colour frame.
override motion_blur: f32 = 0.0;
fn expose_motion(input: PostInput,ownership:f32) -> vec3<f32> {
    let base = input.color.rgb;
    let dt = frame.delta_time;
    if motion_blur<=0.0 || dt<=0.00001 || dt>0.125 || frame.frame_index<=1u
        || frame.reset_reasons!=0u || dot(frame.camera_motion,frame.camera_motion)>36.0
        || input.depth<=0.0 || ownership<0.96 || frame.eye_in!=0u { return base; }
    let full=vec2<i32>(textureDimensions(scene_depth));
    let center=clamp(vec2<i32>(input.uv*vec2<f32>(full)),vec2<i32>(0),full-vec2<i32>(1));
    let solid=surface_at(center);
    if !solid.present || length(view_position(input.uv,input.depth))<1.15 {return base;}
    var world: vec4<f32>;
    if input.depth>0.0 {
        world = vec4<f32>(view_position(input.uv,input.depth)+frame.camera_motion,1.0);
    } else {
        world = vec4<f32>(horizon_view_direction(input.uv),0.0);
    }
    let clip = frame.previous_view_projection*world;
    if clip.w<=0.001 { return base; }
    let uv_last = clip.xy/clip.w*vec2<f32>(0.5,-0.5)+0.5;
    let delta = uv_last-input.uv;
    if dot(delta,delta)>0.132 { return base; }  // abrupt cuts
    // 0..0.65 keeps the existing subtle shutter. Above 0.65 an
    // explicit strong mode lengthens the native velocity trail, not history.
    let strong=smoothstep(0.65,1.0,motion_blur)*select(0.0,1.0,summit_quality>=2u);
    let px = delta*frame.resolution*min(mix(0.94,1.35,strong),0.026*motion_blur/dt*mix(1.0,1.18,strong));
    let speed = length(px);
    if speed<0.78 { return base; }
    let width = min(speed,frame.resolution.y*mix(0.026,0.045,strong));
    let span = (px/speed)*width/frame.resolution;
    let limit = select(select(1,2,summit_quality>0u),select(3,5,summit_quality>=3u),summit_quality>1u)+i32(round(strong*2.0));
    let pairs = min(limit,i32(ceil(width*0.32)));
    var light = base;
    var weight = 1.0;
    // Gather symmetrically, taper the endpoints and reject other depth layers.
    for (var i=1; i<=pairs; i++) {
        let x = f32(i)/(f32(pairs)+0.33);
        for(var j=0; j<2; j++) {
            let uv = input.uv+span*(select(-0.5,0.5,j==1)*x);
            if all(uv>=vec2<f32>(0.0)) && all(uv<=vec2<f32>(1.0)) {
                let depth = depth_at(uv);
                let discontinuity = abs(depth-input.depth)/max(0.000001,max(depth,input.depth));
                let cell=clamp(vec2<i32>(uv*vec2<f32>(full)),vec2<i32>(0),full-vec2<i32>(1));
                let next_surface=surface_at(cell);
                let layer_match=1.0-smoothstep(0.014,0.060,length(display_color(textureLoad(opaque_color,cell,0).rgb)-display_color(textureLoad(scene_color,cell,0).rgb)));
                let normal_match=smoothstep(0.66,0.97,dot(solid.normal,next_surface.normal));
                let w=(1.0-0.33*x*x)*(1.0-smoothstep(0.025,0.18,discontinuity))*layer_match*normal_match*select(0.0,1.0,next_surface.present && depth>0.0);
                light += textureSampleLevel(scene_color,linear_sampler,uv,0.0).rgb*w;
                weight += w;
            }
        }
    }
    return mix(base,light/weight,smoothstep(0.78,2.1,speed));
}


override water_clarity: f32 = 0.5;
override water_waves: bool = true;

// Single optical camera path, actual opaque/scene depth. A visible
// translucent front can shorten the path but is not identified as water
// solely by its depth; the native eye medium is the prerequisite.
fn immerse(c:vec3<f32>,input:PostInput)->vec3<f32>{
    if !mountains() || frame.eye_in>1u || frame.in_lava>0.01 || frame.blindness>0.001 ||
       frame.darkness>0.001 || water_optics<=0.001 || frame.in_water<=0.001 {return c;}
    let mix_water=smoothstep(0.0,1.0,frame.in_water)*water_optics;
    // Native camera-relative geometry, not a screen radial vignette.
    let full_size=vec2<i32>(textureDimensions(opaque_depth));
    let coord=clamp(vec2<i32>(input.uv*vec2<f32>(full_size)),vec2<i32>(0),full_size-vec2<i32>(1));
    let opaque=textureLoad(opaque_depth,coord,0);
    let surf=surface_at(coord);
    var ray=horizon_view_direction(input.uv);
    var endpoint=ray*64.0;
    var travel=64.0;
    if input.depth>0.0 {
        endpoint=view_position(input.uv,input.depth);
        travel=clamp(length(endpoint),0.0,96.0);
        ray=aquatic_unit(endpoint);
    }
    var solid=surf.present && input.depth>0.0;
    var front=false;
    if input.depth>0.0 && !solid && ray.y>0.02 {
        // Depth after translucency may expose a genuine nearer interface.
        // Do not assume the planar mirror's selected height is this lake.
        var back=96.0;
        if opaque>0.0 {back=length(view_position(input.uv,opaque));}
        front=travel+0.075<back;
    }
    if !solid && !front && ray.y>0.20 && frame.eye_in==1u && summit_quality>=2u {
        // On supported RT the nearest, actual fluid hit confirms the exit.
        // Exactly one optional ray; don't change known terrain or glass.
        let hit=aquatic_rt_exit(vec3<f32>(0.0),ray,travel);
        if hit>0.0 && hit<travel {travel=hit;front=true;solid=false;}
    }
    // On raster a sky ray without usable scene depth has no exact interface
    // hit. A conservative bounded optical length keeps the upward window
    // readable; never infer an exit for solid/covered geometry from water_plane.
    if !solid && !front && input.depth<=0.0 && ray.y>0.05 {
        let opening=smoothstep(0.04,0.72,max(frame.eye_light.y,frame.eye_light_smooth.y));
        travel=mix(64.0,clamp(4.2/max(0.10,ray.y),5.5,23.0),opening);
    }
    let dist=clamp(travel,0.0,96.0);
    let sky_eye=clamp(max(frame.eye_light.y,frame.eye_light_smooth.y),0.0,1.0);
    let day=daylight();
    let sky_strength=day*smoothstep(0.02,0.82,sky_eye);
    // The engine knows camera medium and sky exposure. Color follows actual
    // native biome fog without turning nighttime/caves into glowing turquoise.
    let scatter=underwater_scatter(sky_strength,frame.fog_color);
    var bed=linear_color(c);
    if summit_quality>=2u && solid && frame.eye_in==1u && dist<24.0 && water_waves &&
       sky_strength>0.01 && frame.sun_direction.y>0.075 {
        // Actual opaque surface normal and shadow-map water depth. Stained
        // glass/ice, above-water surfaces and the sky fail the fluid probe.
        let probe=aquatic_sun_probe(endpoint,surf.normal);
        if probe.visibility>0.005 {
            let pixel_angle=2.0/max(1.0,abs(frame.projection[1][1])*frame.resolution.y);
            let footprint=dist*pixel_angle/max(0.16,abs(dot(surf.normal,-ray)));
            let focus=aquatic_focus(probe.entry,probe.depth,max(0.09,footprint));
            let source=probe.visibility*day*(1.0-0.72*storm_strength())*cloud_transmission(endpoint);
            let n=max(0.0,dot(surf.normal,-refract(-frame.sun_direction,vec3<f32>(0.0,1.0,0.0),WATER_ETA)));
            let solar=underwater_transmission(probe.depth/max(0.35,frame.sun_direction.y),water_clarity);
            let energy=source*(0.28+0.72*n)*(1.0-smoothstep(10.0,24.0,dist))*1.18;
            bed*=max(vec3<f32>(0.5),vec3<f32>(1.0)+(focus-1.0)*solar*energy);
        }
    }
    var result=mix(scatter,max(bed,vec3<f32>(0.0)),underwater_transmission(dist,water_clarity));

    // Depth-aware quarter-resolution integration replaces the coarse
    // full-screen stratum staircase. The medium owns the contribution:
    // do not absorb the already integrated solar volume a second time.
    if summit_quality>=2u && frame.eye_in==1u && god_rays>0.001 {
        result+=resolve_ultra_volume(input).rgb;
    }
    return display_color(mix(linear_color(c),result,mix_water));
}

// The End - a thin tilted disk in a Schwarzschild lens. Integrate inverse
// radius u=Rs/r against orbital angle. A ray that clears the photon sphere
// can reach the underside of the disk on a second crossing.
override end_dark_sky: bool = true;
override end_concept_style: bool = true;
fn end_dark_sky_active()->bool {
    return end_dark_sky && frame.dimension==1 && end_singularity &&
        frame.eye_in==0u && frame.in_water<=0.001 && frame.in_lava<=0.001 &&
        frame.blindness<0.001 && frame.darkness<0.001 && frame.night_vision<0.001;
}
fn end_galaxy(d: vec3<f32>) -> vec3<f32> {
    let q = d*1.19+vec3<f32>(0.916,0.183,0.568);
    let a = field(q);
    let b = field(q*2.41+a.brg*0.21);
    let latitude = dot(d,vec3<f32>(-0.39,0.88,-0.258));
    let ribbon = exp(-abs(latitude+0.18*(a.b-0.5))*4.1);
    let density = smoothstep(0.22,0.86,0.49*a.r+0.29*b.g+0.22*b.b);
    let blush = mix(vec3<f32>(0.135,0.079,0.39),vec3<f32>(0.39,0.105,0.245),b.r);
    let clouds = blush*(0.16+1.3*ribbon)*density;
    // Keep the same real world-direction star positions and existing lens
    // mapping. The old purple base/blush and broad plume were a painted
    // nebula palette, not radiation required by the disk or the black hole.
    let star_points=star_field(d);
    if !end_dark_sky_active() {
        return vec3<f32>(0.026,0.013,0.060)+clouds+star_points*(0.56+0.41*ribbon);
    }
    // Mostly empty black sky. Keep only faint neutral/cool unresolved
    // starlight and an irregular distant dust lane; never purple fog or
    // a screen-space desaturation of the End. Point stars remain sparse,
    // antialiased and world-anchored, with the native hot/cold stellar hues.
    let dust_lane=exp(-abs(latitude+0.105*(a.b-0.5))*9.2);
    let dusty_cool=select(vec3<f32>(0.026,0.030,0.042),vec3<f32>(0.041,0.050,0.068),end_concept_style);
    let dusty_neutral=select(vec3<f32>(0.046,0.044,0.040),vec3<f32>(0.066,0.063,0.060),end_concept_style);
    let dust=mix(dusty_cool,dusty_neutral,b.r);
    let diffuse_lane=select(0.065+0.66*dust_lane,0.080+0.90*dust_lane,end_concept_style);
    let unresolved=dust*diffuse_lane*density*(0.58+0.42*b.g);
    // Faint cool neutral stellar dust in an almost black field, matching the
    // approved reference atmosphere but generated from existing directions;
    // reference pixels never become a texture or a sky image.
    let background=select(vec3<f32>(0.004,0.0055,0.008),vec3<f32>(0.008,0.010,0.014),end_concept_style)+unresolved;
    return background+star_points*(0.72+0.27*ribbon);
}

override end_lens_detail: bool = true;
fn end_lens_active()->bool {
    return end_lens_detail && frame.dimension==1 && end_singularity &&
        frame.eye_in==0u && frame.in_water<=0.001 && frame.in_lava<=0.001 &&
        frame.blindness<0.001 && frame.darkness<0.001 && frame.night_vision<0.001;
}

// A hue-preserving local shoulder. This is radiance from the disk itself,
// before scene grading; NEVER exposure of the whole End.
fn end_hot_shoulder(c:vec3<f32>,knee:f32,headroom:f32)->vec3<f32> {
    let peak=max(c.r,max(c.g,c.b));
    if peak<=knee {return c;}
    let compressed=knee+headroom*(1.0-exp(-(peak-knee)/headroom));
    return c*(compressed/max(peak,0.00001));
}
fn disk_glow(r: f32, longitude: vec2<f32>, image_id: i32) -> vec4<f32> {
    let detailed=end_lens_active();
    let narrow=end_concept_style && detailed;
    if r<2.94 || r>16.0 { return vec4<f32>(0.0); }
    let heat = 3.04/r;
    let inner = select(smoothstep(2.97,3.39,r),smoothstep(3.0,3.72,r),detailed);
    // A narrower emitting disk radius in the approved more edge-on
    // composition. Retain the actual radius-dependent opacity and both
    // geodesically bent images, not a screen-profile crop.
    let outer_detailed=select(1.0-smoothstep(7.8,14.6,r),1.0-smoothstep(6.7,12.8,r),narrow);
    let outer = select(1.0-smoothstep(7.0,15.8,r),outer_detailed,detailed);
    let time = frame.time;
    // Same 60s closed phase cycles as before. Kepler-like winding with
    // tapered angular filaments, not a static set of concentric neon bands.
    let old_angle=0.82*log(r)-time*0.20943951+sin(log(r)*5.0+time*0.104719755)*0.087;
    let new_angle=1.44*log(r)-time*0.20943951+sin(log(r)*5.3+time*0.104719755)*0.154;
    let angle=select(old_angle,new_angle,detailed);
    let v = longitude*cos(angle)+vec2<f32>(longitude.y,-longitude.x)*sin(angle);
    let radial = log(r)*1.16;
    let q = vec3<f32>(v*0.42,radial+0.05*sin(0.32*time));
    let fog = field(q);
    let turbulence = field(q*vec3<f32>(2.65,2.65,4.1)+fog.brg*0.035);
    let rough = mix(0.46,1.32,0.5*fog.g+0.5*turbulence.g);
    let ridge = sin(radial*40.0+fog.g*4.3+turbulence.b*2.7+0.24*time);
    let turbulent_ridge=sin(radial*24.0+fog.g*7.1+turbulence.b*5.8+0.20*time);
    var waves = 0.65+0.22*ridge;
    if summit_quality>=2u {
        // Narrow shearing threads without a seam in the angular coordinate.
        waves += 0.091*sin(radial*91.0+turbulence.r*4.81+fog.b*5.8);
        waves += 0.154*field(q*vec3<f32>(4.8,4.8,10.0)).a;
    }
    let doppler = clamp(1.0-0.50*longitude.x*sqrt(heat),0.50,1.51);
    let blue = smoothstep(0.15,1.03,heat*doppler);
    let edge = mix(vec3<f32>(0.72,0.126,0.075),vec3<f32>(1.22,0.615,0.209),blue);
    let core = mix(edge,vec3<f32>(1.39,1.26,1.01),smoothstep(0.57,1.26,heat*doppler));
    let flux = inner*outer*rough*pow(heat,0.86)*doppler*(0.78+0.81*waves);
    let secondary = select(1.0,0.695,image_id>0);
    let emission = core*flux*secondary;
    let old_alpha=clamp(outer*inner*1.1,0.0,1.0);
    if !detailed {return vec4<f32>(emission,old_alpha);}
    // Local orbital velocity (~sqrt(Rs/2r)); Doppler asymmetry and
    // gravitational redshift, bounded to retain dramatic color in SDR.
    let velocity=sqrt(0.5/r);
    let dop=clamp(sqrt(1.0-velocity*velocity)/max(0.27,1.0+velocity*longitude.x),0.58,1.48);
    let temp=clamp(pow(3.04/r,0.73)*dop*sqrt(max(0.0,1.0-1.0/r)),0.0,1.25);
    let warm=mix(vec3<f32>(0.43,0.095,0.065),vec3<f32>(1.0,0.42,0.13),smoothstep(0.19,0.69,temp));
    let spectrum=mix(warm,vec3<f32>(1.0,0.89,0.72),smoothstep(0.52,1.11,temp));
    let clumps=smoothstep(0.23,0.76,0.47*fog.r+0.30*turbulence.g+0.23*turbulence.b);
    let braided=clamp(0.73+0.18*turbulent_ridge+0.24*(waves-0.55)+0.31*clumps,0.34,1.35);
    let surface_alpha=clamp(outer*inner*(0.79+0.20*clumps),0.0,0.98);
    // Native Lens V2 retained much more texture but the bent lower arc
    // was too dark in both actual photos (no clipping, however). Redistribute
    // emissive radiance from the true disk-crossing radius and orbital shift.
    // The lensed secondary crossing remains dimmer than the primary, not
    // an image-space ring. Outer cool disk and black hole mask unchanged.
    let inner_band=smoothstep(3.15,3.95,r)*(1.0-smoothstep(6.8,9.7,r));
    let receding=1.0-smoothstep(0.78,1.22,dop);
    let curve_gain=1.0+inner_band*(0.21+0.53*receding+select(0.0,0.35,image_id>0));
    let secondary_image=select(1.0,0.86,image_id>0);
    let intensity=1.45*pow(heat,1.43)*pow(dop,2.30)*braided*surface_alpha*secondary_image*curve_gain;
    // Premultiplied emissivity; the foreground crossing occludes the rear.
    // The secondary image remains independently bent over/under the hole.
    let structured=end_hot_shoulder(spectrum*intensity,0.75,0.50);
    return vec4<f32>(structured,surface_alpha);
}

fn accretion(p: vec2<f32>, impact: f32) -> vec4<f32> {
    let detailed=end_lens_active();
    if impact<0.13 || impact>6.6 { return vec4<f32>(0.0); }
    let radial = p/impact;
    // Same second-order ray equations, alternate physical orbit inclination.
    let tilt = select(0.146,select(0.252,0.155,end_concept_style),detailed);
    let phi = atan2(tilt,-radial.y);
    let az = normalize(vec2<f32>(radial.x*sin(phi),cos(phi)));
    let old_limit=select(select(12,17,summit_quality>0u),select(23,30,summit_quality>=3u),summit_quality>=2u);
    let new_limit=select(select(18,26,summit_quality>0u),select(36,48,summit_quality>=3u),summit_quality>=2u);
    let limit=select(old_limit,new_limit,detailed);
    let h = 3.14159265/f32(limit);
    let crossing = phi/h;
    var u = 0.0;
    var velocity = 1.0/(2.5980762*impact);
    var result = vec4<f32>(0.0);
    var number = 0;
    let count = select(limit,limit*2,summit_quality>0u && impact<select(1.69,1.88,detailed));
    // Symplectic integration, with a corrected first step for the projected radius.
    if !detailed {velocity *= 1.0-h*h/6.0;}
    var hit = crossing;
    var cross_axis = az;
    for (var i=0; i<count; i++) {
        let old = u;
        if detailed {
            // Second-order symplectic leapfrog for du/dphi, u=Rs/r.
            // Unlike the first-order update it keeps strong deflection
            // near the photon orbit stable as quality changes.
            let half_v=velocity+0.5*h*(1.5*u*u-u);
            u+=h*half_v;
            velocity=half_v+0.5*h*(1.5*u*u-u);
        }else{
            u+=h*velocity;
            velocity+=h*(1.5*u*u-u);
        }
        if f32(i+1)>=hit {
            let r = 1.0/max(0.00001,mix(old,u,clamp(hit-f32(i),0.0,1.0)));
            let disk = disk_glow(r,cross_axis,number);
            result += (1.0-result.a)*disk;
            number += 1;
            if result.a>0.995 || number>1 { break; }
            cross_axis = -cross_axis;
            hit += f32(limit);
        }
        if u<=0.0 || u>1.04 { break; }
    }
    return result;
}

fn singularity(d: vec3<f32>, vanilla: vec3<f32>) -> vec3<f32> {
    let detailed=end_lens_active();
    let dark_sky=end_dark_sky_active();
    let axis = vec3<f32>(0.0,0.37935328,0.92525191);
    let right = vec3<f32>(-1.0,0.0,0.0);
    let up = vec3<f32>(0.0,0.92525191,-0.37935328);
    let facing = dot(d,axis);
    let scale = hole_size*0.178;
    // Keep genuinely bright native sky-depth effects (for example beams),
    // but do not multiply a purple vanilla sky wash into the new starfield.
    let native_effects=vanilla*smoothstep(0.36,0.82,luminance(vanilla));
    if facing<0.16 {
        if dark_sky {return end_galaxy(d)+native_effects;}
        return end_galaxy(d)+vanilla*0.38;
    }
    let screen = vec2<f32>(dot(d,right),dot(d,up))/(scale*facing);
    let p = vec2<f32>(screen.x*0.986-screen.y*0.166,screen.x*0.166+screen.y*0.986);
    let b = max(0.00001,length(p));
    let lens = smoothstep(0.16,0.84,facing)*clamp((0.109+scale)*0.71/max(0.14,b-0.78),0.0,1.39);
    let bent = normalize(d+(axis*facing-d)*(lens/max(0.0001,sqrt(max(0.0,1.0-facing*facing)))));
    // Sample stars and unresolved dust AFTER the same world-direction
    // deflection. Do not lay an unwarped sky image over the black shadow.
    let bg = end_galaxy(bent)+select(vanilla*0.38,vec3<f32>(0.0),dark_sky);
    let disk = accretion(p,b);
    let side = clamp(1.0-p.x*0.25,0.5,1.45);
    let aureole = vec3<f32>(0.48,0.21,0.106)*exp(-max(0.0,b-1.0)*1.73)*side;
    let haze = vec3<f32>(0.64,0.281,0.093)*exp(-abs(p.y)*2.6-b*0.47)*side;
    let glow = (aureole+haze)*smoothstep(0.94,1.06,b);
    let visible = smoothstep(0.998,1.044,b);
    let ring = exp(-abs(b-1.002)*121.0)+0.27*exp(-abs(b-1.01)*28.0);
    let photon = vec3<f32>(1.32,0.81,0.45)*side*ring;
    let deep = mix(select(vec3<f32>(0.002,0.001,0.005),vec3<f32>(0.001,0.001,0.0015),dark_sky),bg,visible);
    // Preserve bright engine beams in front of the sky when they write no depth.
    let effects = native_effects;
    let rim = vec3<f32>(0.211,0.072,0.017)*exp(-abs(b-1.48)*3.6)*side;
    if !detailed {
        return deep*(1.0-disk.a)+disk.rgb+glow+photon*(1.0-0.55*disk.a)+effects+rim*smoothstep(0.99,1.22,b);
    }
    // A genuinely thin photon ridge with a modest warm corona. The footprint
    // is derived from native angular scale, not dFdx/dFdy in divergent flow.
    let footprint=clamp(1.2/(max(0.04,scale)*max(0.2,facing)*max(frame.resolution.y,1.0)),0.0035,0.023);
    let ring_radius=1.006;
    let ring_distance=abs(b-ring_radius);
    let ring_core=exp(-ring_distance/max(0.004,footprint*0.78));
    let ring_wing=0.23*exp(-ring_distance/0.028);
    let photon_color=mix(vec3<f32>(0.72,0.36,0.155),vec3<f32>(1.0,0.79,0.53),smoothstep(0.46,1.40,side));
    let photon_radiance=photon_color*(ring_core+ring_wing)*(0.50+0.51*side);
    let corona=vec3<f32>(0.18,0.077,0.045)*exp(-max(0.0,b-1.02)*2.6)*side;
    let equatorial_haze=vec3<f32>(0.15,0.058,0.029)*exp(-abs(p.y)*4.4-b*0.65)*side;
    let halo=(corona+equatorial_haze)*smoothstep(0.99,1.08,b);
    let disk_lensed=disk.rgb+photon_radiance*(1.0-disk.a*0.76)+halo*(1.0-disk.a*0.32);
    let emission_local=end_hot_shoulder(disk_lensed,0.82,0.42);
    // Foreground desk may legitimately cross the black shadow. No art or
    // ring is stamped on scene geometry; post gate stays depth==0.
    return deep*(1.0-disk.a)+emission_local+effects;
}

// Bilateral reconstruction of the actual low-resolution shadowed volume.
// Sky and foreground silhouettes cannot borrow radiance from unrelated depth.
fn resolve_ultra_volume(input:PostInput)->vec4<f32> {
    if input.depth<=0.0 || summit_quality==0u || god_rays<=0.001 {return vec4<f32>(0.0);}
    if summit_quality<2u {return textureSampleLevel(ultra_volume,linear_sampler,input.uv,0.0);}
    let small_size=vec2<i32>(textureDimensions(ultra_volume));
    let xy=input.uv*vec2<f32>(small_size)-vec2<f32>(0.5);
    let lo=vec2<i32>(floor(xy));let f=fract(xy);
    let center_dist=min(length(view_position(input.uv,input.depth)),volume_reach);
    let tolerance=max(0.70,center_dist*0.066);
    var weighted=vec4<f32>(0.0);var total=0.0;
    for(var i=0i;i<4i;i+=1i){
        let off=vec2<i32>(i%2i,i/2i);
        let pix=clamp(lo+off,vec2<i32>(0),small_size-vec2<i32>(1));
        let uv=(vec2<f32>(pix)+vec2<f32>(0.5))/vec2<f32>(small_size);
        let z=depth_at(uv);if z<=0.0 {continue;}
        let dist=min(length(view_position(uv,z)),volume_reach);
        let same=1.0-smoothstep(tolerance,tolerance*2.5,abs(dist-center_dist));
        let bilinear=select(1.0-f.x,f.x,off.x==1i)*select(1.0-f.y,f.y,off.y==1i);
        let w=same*bilinear;
        weighted+=textureLoad(ultra_volume,pix,0)*w;total+=w;
    }
    return weighted/max(total,0.35);
}

// Optional distance-only spatial AA of opaque terrain. Keep foreground,
// sky, emissive and translucent layers untouched. The outer ring cannot
// leap across rejected inner neighbours or blend across far silhouettes.
struct DistantFilter {
    delta: vec3<f32>,
    amount: f32,
}
fn distant_neighbor(q:vec2<i32>,size:vec2<i32>,center_z:f32,center_pos:vec3<f32>,
                    n:vec3<f32>,c:vec3<f32>,distance:f32)->vec4<f32>{
    if any(q<vec2<i32>(0)) || any(q>=size) {return vec4<f32>(0.0);}
    let z=textureLoad(scene_depth,q,0);
    let oz=textureLoad(opaque_depth,q,0);
    if z<=0.0 || oz<=0.0 {return vec4<f32>(0.0);}
    let layer=abs(z-oz)/max(0.000001,max(z,oz));
    let depth_diff=abs(z-center_z)/max(0.000001,max(z,center_z));
    if layer>0.002 || depth_diff>0.036 {return vec4<f32>(0.0);}
    let surf=surface_at(q);
    if !surf.present || surf.data<0.0 || dot(surf.normal,surf.normal)<0.5 {return vec4<f32>(0.0);}
    let sn=normalize(surf.normal);
    let ndot=dot(n,sn);
    if ndot< -0.06 {return vec4<f32>(0.0);}
    let uv=(vec2<f32>(q)+vec2<f32>(0.5))/vec2<f32>(size);
    let dp=view_position(uv,z)-center_pos;
    let separation=length(dp);
    let max_separation=clamp(distance*0.012,0.95,1.95);
    if separation>max_separation {return vec4<f32>(0.0);}
    let plane=max(abs(dot(n,dp)),abs(dot(sn,dp)));
    let tolerance=min(0.55,0.16+distance*0.0016);
    // Same-face pixels can be a few projected texels apart. Adjacent top/side
    // microsteps may legitimately have orthogonal normals; accept them only
    // when the world-space endpoints are within a single nearby block edge.
    let continuity=1.0-smoothstep(tolerance*0.48,tolerance,plane);
    let corner=(1.0-smoothstep(0.56,1.18,separation))*
        (1.0-smoothstep(0.44,0.86,plane))*0.66;
    let face=smoothstep(0.58,0.94,ndot);
    let geometry=mix(corner,continuity,face);
    if geometry<=0.001 {return vec4<f32>(0.0);}
    let sample_color=display_color(textureLoad(scene_color,q,0).rgb);
    let opaque_sample=display_color(textureLoad(opaque_color,q,0).rgb);
    let layer_match=1.0-smoothstep(0.006,0.022,length(sample_color-opaque_sample));
    // Limit only very strong color discontinuities; retain the palette
    // while allowing distant same-material subpixel shimmer to settle.
    let texture_match=1.0-smoothstep(0.31,0.68,length(sample_color-c));
    let depth_match=1.0-smoothstep(0.013,0.036,depth_diff);
    let w=geometry*layer_match*texture_match*depth_match*
        (1.0-smoothstep(max_separation*0.72,max_separation,separation));
    return vec4<f32>(sample_color-c,w);
}
fn distant_filter(input:PostInput,ownership:f32)->DistantFilter {
    if distant_softness<=0.0 || input.depth<=0.0 || ownership<0.96
        || frame.eye_in!=0u || frame.in_water>0.001 || frame.in_lava>0.001 {
        return DistantFilter(vec3<f32>(0.0),0.0);
    }
    let p=view_position(input.uv,input.depth);
    let distance=length(p);
    let amount=clamp(distant_softness,0.0,1.0)*smoothstep(72.0,150.0,distance);
    if amount<=0.001 {return DistantFilter(vec3<f32>(0.0),0.0);}
    let size=vec2<i32>(textureDimensions(scene_depth));
    if any(size<=vec2<i32>(2)) {return DistantFilter(vec3<f32>(0.0),0.0);}
    let xy=clamp(vec2<i32>(input.uv*vec2<f32>(size)),vec2<i32>(0),size-vec2<i32>(1));
    let center=surface_at(xy);
    if !center.present || center.data<0.0 || dot(center.normal,center.normal)<0.5 {
        return DistantFilter(vec3<f32>(0.0),0.0);
    }
    let n=normalize(center.normal);
    let center_z=textureLoad(scene_depth,xy,0);
    let center_oz=textureLoad(opaque_depth,xy,0);
    if center_z<=0.0 || center_oz<=0.0 ||
       abs(center_z-center_oz)/max(0.000001,max(center_z,center_oz))>0.002 {
        return DistantFilter(vec3<f32>(0.0),0.0);
    }
    let center_uv=(vec2<f32>(xy)+vec2<f32>(0.5))/vec2<f32>(size);
    let center_pos=view_position(center_uv,center_z);
    let c=display_color(textureLoad(scene_color,xy,0).rgb);
    var sum=vec3<f32>(0.0);
    var total=0.0;
    var inner_total=0.0;
    // Four cardinal taps at one pixel. A second pixel contributes only
    // well beyond the foreground and after an accepted first pixel.
    let outer_ramp=smoothstep(103.0,176.0,distance);
    for(var i=0i;i<4i;i+=1i){
        var off=vec2<i32>(1,0);
        if i==1i {off=vec2<i32>(-1,0);}
        if i==2i {off=vec2<i32>(0,1);}
        if i==3i {off=vec2<i32>(0,-1);}
        let first=distant_neighbor(xy+off,size,center_z,center_pos,n,c,distance);
        sum+=first.rgb*first.a;total+=first.a;inner_total+=first.a;
        if outer_ramp>0.001 && first.a>0.16 {
            let second=distant_neighbor(xy+off*2,size,center_z,center_pos,n,c,distance);
            let w=second.a*outer_ramp*0.67*smoothstep(0.16,0.66,first.a);
            sum+=second.rgb*w;total+=w;
        }
    }
    // Confidence uses the inner ring, so an isolated edge cannot delegate
    // validity to farther pixels. At most 0.70 of weighted neighbour color.
    let confidence=smoothstep(0.94,2.2,inner_total);
    return DistantFilter(sum/max(total,1.0)*amount*confidence*0.70,amount);
}

// R23f macro-normal from real world depth, only declared opaque snow.
// No random textures, no depth blur, no painting slopes that are not there.
// Four paired endpoints and intervening midpoints at a 4--7 block footprint are rejected
// if disconnected, behind transparency, across sky or not snow.
fn snow_shape_sample(q:vec2<i32>,size:vec2<i32>,p:vec3<f32>,n:vec3<f32>,radius:f32)->vec4<f32> {
    if any(q<vec2<i32>(0)) || any(q>=size) {return vec4<f32>(0.0);}
    let z=textureLoad(scene_depth,q,0);
    let oz=textureLoad(opaque_depth,q,0);
    if z<=0.0 || oz<=0.0 || abs(z-oz)/max(0.000001,max(z,oz))>0.002 {
        return vec4<f32>(0.0);
    }
    // Water/glass without a depth write could otherwise share opaque depth.
    let front=display_color(textureLoad(scene_color,q,0).rgb);
    let opaque=display_color(textureLoad(opaque_color,q,0).rgb);
    if length(front-opaque)>0.025 {return vec4<f32>(0.0);}
    let surf=surface_at(q);
    if !surf.present || abs(surf.data-0.16)>0.008 ||
       dot(surf.normal,surf.normal)<0.5 || dot(n,surf.normal)< -0.08 {
        return vec4<f32>(0.0);
    }
    let uv=(vec2<f32>(q)+vec2<f32>(0.5))/vec2<f32>(size);
    let d=view_position(uv,z)-p;
    let sep=length(d);
    if sep<radius*0.28 || sep>radius*2.20 || abs(dot(n,d))>radius*1.10 {
        return vec4<f32>(0.0);
    }
    return vec4<f32>(d,1.0);
}
fn snow_macro_shape(input:PostInput, scene:vec3<f32>, ownership:f32)->vec3<f32> {
    if summit_quality<3u || ownership<0.96 || input.depth<=0.0 ||
       !mountains() || frame.eye_in!=0u || frame.in_water>0.001 ||
       frame.in_lava>0.001 || frame.blindness>0.001 || frame.darkness>0.001 ||
       frame.night_vision>0.001 {
        return scene;
    }
    let size=vec2<i32>(textureDimensions(scene_depth));
    let xy=clamp(vec2<i32>(input.uv*vec2<f32>(size)),vec2<i32>(0),size-vec2<i32>(1));
    let s=surface_at(xy);
    if !s.present || abs(s.data-0.16)>0.008 || dot(s.normal,s.normal)<0.5 {return scene;}
    let z=textureLoad(scene_depth,xy,0);
    let oz=textureLoad(opaque_depth,xy,0);
    if z<=0.0 || oz<=0.0 || abs(z-oz)/max(0.000001,max(z,oz))>0.002 {return scene;}
    let uv=(vec2<f32>(xy)+vec2<f32>(0.5))/vec2<f32>(size);
    let p=view_position(uv,z);
    let dist=length(p);
    let n=normalize(s.normal);
    let range=smoothstep(86.0,145.0,dist)*(1.0-smoothstep(460.0,720.0,dist));
    // Genuine geometrically sunless snow only. No fake sunlight through a
    // shadow map or changing a front-lit surface's direct contribution.
    let back=1.0-smoothstep(-0.02,0.16,dot(n,frame.sun_direction));
    let gate=range*back*daylight()*smoothstep(0.02,0.30,frame.sun_direction.y)*
        smoothstep(0.40,0.94,s.smoothness)*(1.0-0.64*storm_strength());
    if gate<=0.005 {return scene;}
    let radius=mix(4.0,7.0,smoothstep(120.0,380.0,dist));
    let pix=i32(clamp(round(0.5*frame.resolution.y*abs(frame.projection[1].y)*radius/max(dist,1.0)),3.0,28.0));
    // One static call site for endpoints and midpoints in the large composite.
    let offsets=array<vec2<i32>,4>(vec2<i32>(-pix,0),vec2<i32>(pix,0),
        vec2<i32>(0,-pix),vec2<i32>(0,pix));
    var taps:array<vec4<f32>,4>;
    for(var i=0i;i<8i;i+=1i){
        let k=i%4i;
        let middle=i>=4i;
        let offset=select(offsets[k],offsets[k]/vec2<i32>(2),middle);
        let sample_radius=select(radius,radius*0.5,middle);
        let t=snow_shape_sample(xy+offset,size,p,n,sample_radius);
        if t.w<0.5 {return scene;}
        if !middle {taps[k]=t;}
    }
    let a=taps[0];
    let b=taps[1];
    let c=taps[2];
    let d=taps[3];
    if a.w*b.w*c.w*d.w<0.5 {return scene;}
    let area=cross(b.xyz-a.xyz,d.xyz-c.xyz);
    if dot(area,area)<0.001 {return scene;}
    let raw=normalize(area);
    let mac=select(-raw,raw,dot(raw,n)>=0.0);
    let alignment=dot(n,mac);
    if alignment<0.45 {return scene;}
    let confidence=smoothstep(0.45,0.78,alignment);
    let h=frame.sun_direction.xz;
    let axis=h/max(length(h),0.0001);
    // Upward hemisphere and weak azimuthal sky gradient, not Lambert sun.
    // Only the *difference* between measured macro and local cardinal face
    // is applied: exactly zero on a genuinely planar quad.
    let local=0.66*clamp(n.y,-0.3,1.0)+0.34*dot(n.xz,axis);
    let broad=0.66*clamp(mac.y,-0.3,1.0)+0.34*dot(mac.xz,axis);
    let shape=clamp(broad-local,-0.20,0.65);
    let signed_curve=dot((a.xyz+b.xyz+c.xyz+d.xyz)*0.25,n);
    let concave=smoothstep(radius*0.10,radius*0.42,signed_curve);
    let convex=smoothstep(radius*0.10,radius*0.42,-signed_curve);
    let delta=clamp(0.38*shape-0.045*concave+0.020*convex,-0.08,0.25);
    // Work inside existing diffuse shadow range; no global grade, no
    // highlight/white clipping. Protect the original cool shadow chroma.
    let snow_highlight_guard=1.0-smoothstep(0.65,0.90,luminance(scene));
    return scene*(1.0+delta*gate*confidence*snow_highlight_guard);
}

fn post(input: PostInput) -> vec4<f32> {
    let ownership=opaque_receiver_weight(input);
    let shutter = expose_motion(input,ownership);
    var scene=display_color(shutter);
    scene=snow_macro_shape(input,scene,ownership);
    let distant=distant_filter(input,ownership);
    if distant.amount>0.0 {scene=max(scene+distant.delta,vec3<f32>(0.0));}
    if ownership>0.002 {scene=mix(scene,relight(scene,input.uv,input.depth),ownership);}
    let end_sky = frame.dimension==1 && input.depth<=0.0 && end_singularity && frame.eye_in==0u && frame.blindness<0.001 && frame.darkness<0.001;
    if end_sky { scene = singularity(horizon_view_direction(input.uv),scene); }
    if summit_quality>=3u && input.depth > 0.0 && detail_strength > 0.0 {
        let texel = 1.0 / frame.resolution;
        let lo = vec2<f32>(texel.x,0.0);
        let up = vec2<f32>(0.0,texel.y);
        // The four original cardinal samples, same order, texture and LOD.
        // One static instruction site keeps the combined RT stage within
        // the native validator limit without removing any dynamic taps.
        let detail_offsets=array<vec2<f32>,4>(-lo,lo,-up,up);
        var detail_sum=vec3<f32>(0.0);
        for(var i=0;i<4;i++) {
            let sample_rgb=textureSampleLevel(previous,linear_sampler,input.uv+detail_offsets[i],0.0).rgb;
            detail_sum+=sample_rgb;
        }
        let mean=detail_sum*0.25;
        let change = luminance(display_color(input.color.rgb)-display_color(mean));
        let unsharp = change * (1.0-smoothstep(0.025,0.095,abs(change)));
        // Natural softness means avoiding artificial sharpening halos,
        // not blurring the Minecraft pixel textures. Only opaque geometry
        // is attenuated; the water optics, sky and underwater remain 0.6.7.
        var sharpen=1.0;
        if frame.eye_in==0u && ownership>0.002 {
            let d=input.depth;
            let z0=depth_at(clamp(input.uv-lo,vec2<f32>(0.0),vec2<f32>(1.0)));
            let z1=depth_at(clamp(input.uv+lo,vec2<f32>(0.0),vec2<f32>(1.0)));
            let z2=depth_at(clamp(input.uv-up,vec2<f32>(0.0),vec2<f32>(1.0)));
            let z3=depth_at(clamp(input.uv+up,vec2<f32>(0.0),vec2<f32>(1.0)));
            let discontinuity=max(max(abs(z0-d)/max(0.000001,max(z0,d)),abs(z1-d)/max(0.000001,max(z1,d))),
                max(abs(z2-d)/max(0.000001,max(z2,d)),abs(z3-d)/max(0.000001,max(z3,d))));
            let depth_agreement=1.0-smoothstep(0.006,0.040,discontinuity);
            let distance=length(view_position(input.uv,d));
            let natural=mix(0.58,0.10,smoothstep(42.0,125.0,distance))*depth_agreement;
            sharpen=mix(1.0,natural,ownership);
        }
        // The optional distant filter also damps the existing distant unsharp,
        // leaving all original near/disabled behavior unchanged.
        sharpen*=1.0-0.78*distant.amount;
        scene=max(scene+vec3<f32>(unsharp*detail_strength*sharpen),vec3<f32>(0.0));
    }
    let gi_resolved=resolve_ultra_gi_weighted(input,linear_color(scene),ownership);
    let gi_scene=gi_resolved.color;
    let weather_scene=integrated_weather_weighted(input,gi_scene,ownership);
    var light=weather_scene;
    if ownership>0.002 {
        // Translucent materials already fogged the true visible face in the
        // material stage. A depth buffer pointing below the surface must
        // not reapply the opaque terrain's contact and aerial veil.
        light=mix(weather_scene,linear_color(aerial(display_color(weather_scene),input.uv,input.depth,ownership,gi_resolved.ao)),ownership);
    }
    // Geometry-shadowed world-volume integration (premultiplied linear RGB and extinction).
    let vol=select(resolve_ultra_volume(input)*ownership,vec4<f32>(0.0),frame.eye_in==1u);
    light=light*(1.0-clamp(vol.a,0.0,1.0))+max(vol.rgb,vec3<f32>(0.0));
    let bloom_full=vec2<i32>(textureDimensions(scene_depth));
    let bloom_cell=clamp(vec2<i32>(input.uv*vec2<f32>(bloom_full)),vec2<i32>(0),bloom_full-vec2<i32>(1));
    let emitter_surface=surface_at(bloom_cell);
    // Preserve source texture and keep cave aperture/sky legible. Light
    // spreads on neighboring dark geometry rather than flattening its core.
    let emitter_pixel=emitter_surface.present && emitter_surface.data< -0.25;
    let core=select(1.0,0.36,emitter_pixel || (input.depth<=0.0 && frame.eye_light_smooth.y<0.50));
    light+=textureSampleLevel(bloom_b,linear_sampler,input.uv,0.0).rgb*bloom*
        select(0.55,1.0,summit_quality>0u)*core;
    // R17B wide lobe is opt-in. Its source is separately tagged, visible
    // linear HDR; the original R15 narrow core stays byte-identical.
    if summit_quality>0u && bloom_wide>0.001 && bloom>0.001 && frame.eye_in==0u {
        let wide=textureSampleLevel(bloom_wide_b,linear_sampler,input.uv,0.0);
        let strength=clamp(bloom_wide,0.0,1.0);
        // Saturating source-density normalization BEFORE the cap preserves the
        // monotonic radial profile of a continuous emitting slab.
        let density_keep=1.0/(1.0+6.0*clamp(wide.a,0.0,1.0));
        let spill=wide.rgb*(6.0*min(bloom,0.12)*strength*density_keep);
        let peak=max(spill.r,max(spill.g,spill.b));
        // Local chromatic cap for unusually large lava/bright surfaces;
        // does not modify the emitter, camera grade, or narrow bloom.
        let bounded=spill*min(1.0,0.18*strength/max(peak,0.000001));
        light+=bounded*select(1.0,0.20,emitter_pixel);
    }
    light += textureSampleLevel(rays, linear_sampler, input.uv, 0.0).rgb;
    var c = display_color(light);

    // Deep in a cave, the eye opens a little; under the open sky, it doesn't.
    let eye = frame.eye_light_smooth;
    let lit = max(eye.x, eye.y * mix(0.3, 1.0, daylight()));
    c *= exposure * mix(1.07, 1.0, smoothstep(0.0, 0.6, lit));
    let adapted=textureLoad(eye_adapt_state,vec2<i32>(0),0);
    // Genuine previous-frame metering; keep HDR curve and world contrast.
    if frame.eye_in==0u && adapted.a>0.5 {c*=clamp(adapted.x,1.0,1.78);}

    // Lift dark reflectances while preserving black and bright sources.
    if frame.eye_in == 0u && mountains() && input.depth > 0.0 {
        // Open the darkest crevices gently, rather than gray-lifting the
        // whole middle range and removing meaningful lighting contrast.
        let toe = 1.0 - smoothstep(0.045, 0.31, luminance(c));
        let shade_gain = mix(0.16,0.28,daylight());
        let shadow_curve = pow(max(c,vec3<f32>(0.0)),vec3<f32>(0.64));
        let lift = mix(c,shadow_curve,toe * shade_gain);
        let world_p = view_position(input.uv,input.depth);
        let fade = (1.0-0.53*smoothstep(65.0,250.0,length(world_p)))*(1.0-smoothstep(0.08,0.72,vanilla_fog(world_p)));
        c = mix(c,lift,fade*ownership);
    }
    c = immerse(c,input);

    c = shoulder(c);
    // Contrast is a display-space look for the 0..1 range. Leave highlights above
    // white alone: the API 0.2 float frame can carry them through to the tone curve.
    let graded = c * c * (3.0 - 2.0 * c);
    c = mix(c, select(graded, c, c > vec3<f32>(1.0)), contrast);
    c = mix(vec3<f32>(luminance(c)), c, saturation);
    // Gentle chroma roll-off: preserve naturally muted materials and compress only the strongest chroma,
    // with a little extra restraint on neon vegetation. Hue and texture stay intact.
    let extreme=max(c.r,max(c.g,c.b))-min(c.r,min(c.g,c.b));
    let green=smoothstep(0.025,0.30,c.g-max(c.r,c.b));
    let chroma=smoothstep(0.24,0.67,extreme)*(0.055+green*0.085);
    c=mix(c,vec3<f32>(luminance(c)),chroma);
    // Neutral shoulder holds detail from bright stone/clouds rather than clipping white surfaces.
    // Keep HDR's extra headroom, reduce only SDR highlights.
    if frame.hdr==0u {
        let highlight=max(c-vec3<f32>(0.72),vec3<f32>(0.0));
        let soft=min(c,vec3<f32>(0.72))+vec3<f32>(0.28)*(vec3<f32>(1.0)-exp(-highlight/0.28));
        c=mix(c,soft,0.82);
    }

    if vignette > 0.0 {
        let aspect = frame.resolution.x / frame.resolution.y;
        let d = length((input.uv - 0.5) * vec2<f32>(aspect, 1.0)) / length(vec2<f32>(aspect, 1.0) * 0.5);
        c *= 1.0 - smoothstep(0.45, 1.15, d) * vignette;
    }
    // Half a step of 8-bit noise hides banding in skies and glows.
    c += (ign(input.pixel) - 0.5) / 255.0;
    return vec4<f32>(linear_color(c), 1.0);
}
