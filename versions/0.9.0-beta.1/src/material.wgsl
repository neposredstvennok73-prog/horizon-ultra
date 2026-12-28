// The lit colour of each point of terrain, before Horizon's alpha test and fog.
// Vanilla's own is albedo * shaded_tint * lightmap; Daybreak lights the Overworld itself, with the
// sun or moon (shadowed), the sky and blocks, and leaves other dimensions close to vanilla.
override shadows: bool = true;
override shadow_softness: u32 = 1u;
override sun_strength: f32 = 0.94;
override ambient_strength: f32 = 0.98;
override block_light_strength: f32 = 1.0;
override colored_lights: bool = true;
override reflections: bool = false;
override screen_reflections: bool = true;
override water_clarity: f32 = 0.5;
override relight_entities: bool = true;
override grass_detail: bool = false;
override distant_light_balance: f32 = 0.0;
override natural_light: f32 = 0.0;
override vegetation_softness: f32 = 0.0;

fn is_foliage(material: u32) -> bool {
    return (material >= MAT_LEAVES && material <= MAT_TALL_UPPER) || material == MAT_VINE;
}

// Pigment normalization of overly vivid green foliage only; does not touch
// the global grade, alpha coverage, biome variation or brighter texel detail.
// The luminance-neutral blend avoids darkening all leaves to hide saturation.
fn natural_green_reflectance(c:vec3<f32>,amount:f32)->vec3<f32>{
    if amount<=0.0 {return c;}
    let y=luminance(c);
    let excess=max(0.0,c.g-max(c.r,c.b))/max(0.10,y);
    let vivid=smoothstep(0.13,0.50,excess)*smoothstep(0.07,0.26,y);
    return mix(c,vec3<f32>(y),clamp(amount,0.0,1.0)*vivid*0.38);
}

// Canopy fill is restricted to real local skylight and vegetation reflectance.
// Direct-light shafts are exclusively the geometric PCF/RT shadow result; no
// projected procedural sun spots or altitude-driven ambient floor.
override canopy_light: f32 = 0.88;
fn forest_light(input: MaterialInput, sunlit: f32) -> vec3<f32> {
    if summit_quality==0u || canopy_light<=0.0 || frame.eye_in!=0u ||
       !(is_foliage(input.material) || input.material==8u || input.material==10u) ||
       frame.sun_direction.y<=-0.035 { return vec3<f32>(0.0); }
    let sky = smoothstep(0.025,0.56,input.light.y);
    let shaded = 1.0-smoothstep(0.05,0.32,sunlit);
    let day = daylight()*(1.0-0.55*frame.rain);
    // Broad, low-energy green/cool diffuse bounce near the actual canopy.
    // Ground/wood receives less of it than foliage.
    let leaf = select(0.72,1.0,is_foliage(input.material));
    let upwards = 0.84+0.16*max(input.normal.y,0.0);
    // A gently neutral-cool sky bounce instead of additional green paint.
    // Existing real local sky access and actual shadow gate remain; no cave
    // floor or post foliage veil. Local albedo still controls the hue.
    return vec3<f32>(0.138,0.159,0.168)*sky*shaded*day*leaf*upwards*clamp(canopy_light,0.0,1.6);
}

// Private End lookdev. Exact sprite tags, NOT replacement material ids: all
// pre-existing Overworld/Nether classification, weather, optics stay intact.
const END_STONE_TAG:u32=1u;
const END_OBSIDIAN_TAG:u32=2u;
override end_surface_light:f32=1.0;
override end_visibility:f32=1.0;
override end_concept_style:bool=true;
fn end_look_allowed()->bool {
    return frame.dimension==1 && end_singularity && summit_quality>0u &&
        frame.eye_in==0u && frame.in_water<=0.001 && frame.in_lava<=0.001 &&
        frame.blindness<0.001 && frame.darkness<0.001 && frame.night_vision<0.001;
}
fn end_solid(input:MaterialInput)->bool {
    return !input.translucent && input.fluid==0u && input.emission<=0.001 && input.albedo.a>0.99;
}
fn end_terrain_light(input:MaterialInput,albedo:vec3<f32>,vertex_tint:vec3<f32>,local:vec3<f32>)->vec3<f32> {
    // Native normal and baked vertex tint retain the real block corners/AO.
    // Two diffuse hemispheres: muted cool galaxy fill, warm disk-facing
    // incidence, no fake Sun/shadow map or view-dependent emissive edge.
    let n=normalize(input.normal);
    let concept_style_active=end_concept_style && end_look_allowed();
    let central_axis=vec3<f32>(0.0,0.37935328,0.92525191);
    // Bright approaching disk lobe corresponds to world +X (screen left
    // only when actually facing +Z). Fixed directional emitter, not a
    // camera-following light, no hand-placed ground highlights.
    let key=normalize(central_axis+vec3<f32>(0.33*hole_size,-0.04,0.0));
    let axis=select(central_axis,key,concept_style_active);
    let hemi=clamp(0.5+0.5*n.y,0.0,1.0);
    let disk_inc=max(0.0,dot(n,axis));
    var direct_vis=1.0;
    // Native map follows engine Sun/Moon, not the End disk in general.
    // Sample true mapped shadows ONLY if runtime direction actually agrees.
    // Otherwise rely on real faceted geometry and baked AO, never projected
    // invented pillar silhouettes. No guarantee of cast shadows.
    if concept_style_active && shadows && frame.has_shadow!=0u && disk_inc>0.015 &&
       dot(frame.light_direction/max(length(frame.light_direction),0.0001),key)>0.995 {
        direct_vis=sun_shadow_map_filtered(input.position,n,disk_inc,1.12);
    }
    let tint=vertex_tint/mix(1.0,face_shade(n),0.44);
    let reflectance=linear_color(albedo*tint);
    let old_sky=mix(vec3<f32>(0.017,0.020,0.038),vec3<f32>(0.23,0.26,0.36),hemi);
    let neutral_sky=mix(vec3<f32>(0.016,0.018,0.023),vec3<f32>(0.16,0.18,0.20),hemi);
    let sky=select(old_sky,neutral_sky,concept_style_active);
    let disk=select(vec3<f32>(0.34,0.178,0.073),vec3<f32>(1.12,0.60,0.26),concept_style_active)*disk_inc*direct_vis;
    // Use actual block light in the existing local term; no assumed End
    // Crystal position, no fabricated point light. Preserve AO via tint.
    var local_radiance=linear_color(local);
    // In unlit terrain the legacy underworld ambient carries a purple fog
    // tint. Slightly neutralize *only* that material irradiance; any native
    // block or colored light retains its previous hue and brightness.
    if concept_style_active && input.light.x<=0.001 && length(input.colored_light)<0.001 {
        local_radiance=mix(local_radiance,vec3<f32>(luminance(local_radiance)),0.48);
    }
    let diffuse=reflectance*(local_radiance+sky+disk);
    let is_obsidian=(input.tags&END_OBSIDIAN_TAG)!=0u;
    let native_luma=clamp(luminance(albedo),0.0,1.0);
    let rough=mix(0.90,mix(0.58,0.42,smoothstep(0.055,0.21,native_luma)),select(0.0,1.0,is_obsidian));
    let f0=select(0.024,0.046,is_obsidian);
    let v=-input.position/max(length(input.position),0.0001);
    let nv=clamp(dot(n,v),0.0,1.0);
    let reflected=reflect(-v,n);
    // Rough dielectric Fresnel lobe, with upper hemisphere access reduced
    // by the ACTUAL native AO proxy. Never draw a mirror/copper rim or
    // make obsidian white; texture luminance still modulates reflection.
    let lobe=0.34+0.48*(1.0-rough);
    let fresnel=min(0.092,f0+(1.0-f0)*pow(1.0-nv,5.0)*pow(1.0-rough,2.0));
    // Obsidian's actual vanilla sprite median luminance is only 4/255.
    // In the End the luminous disk and nebula occupy the full celestial
    // sphere, not merely an Overworld upper-sky dome. Integrate a broader
    // subdued purple environment in the obsidian dielectric lobe ONLY.
    // Diffuse texture, dielectric F0, AO proxy and specular cap are intact.
    let old_low=select(vec3<f32>(0.032,0.040,0.064),vec3<f32>(0.17,0.20,0.31),is_obsidian);
    let old_high=select(vec3<f32>(0.24,0.28,0.43),vec3<f32>(0.33,0.41,0.62),is_obsidian);
    let neutral_low=select(vec3<f32>(0.032,0.039,0.046),vec3<f32>(0.125,0.14,0.17),is_obsidian);
    let neutral_high=select(vec3<f32>(0.20,0.22,0.25),vec3<f32>(0.30,0.32,0.37),is_obsidian);
    let env_low=select(old_low,neutral_low,concept_style_active);
    let env_high=select(old_high,neutral_high,concept_style_active);
    let env=mix(env_low,env_high,smoothstep(-0.44,0.83,reflected.y));
    // Warm specular glint only when actual reflected direction sees the
    // approaching disk. Existing Fresnel, native texture grain, AO and
    // linear radiance cap keep obsidian dark instead of turning it gold.
    let disk_reflect=select(vec3<f32>(0.36,0.16,0.064),vec3<f32>(1.35,0.64,0.24),concept_style_active)*
        pow(max(0.0,dot(reflected,axis)),mix(19.0,3.0,rough))*direct_vis;
    let ao_proxy=clamp(luminance(vertex_tint)/max(face_shade(n),0.20),0.0,1.0);
    let grain=select(0.45,0.60+0.62*smoothstep(0.035,0.19,native_luma),is_obsidian);
    let specular=min(vec3<f32>(0.035),(env+disk_reflect)*(fresnel*lobe*grain*ao_proxy*smoothstep(0.0,0.12,nv)));
    return display_color(diffuse+specular);
}
fn end_native_ramp(d:f32,start:f32,finish:f32)->f32 {
    if d<=start {return 0.0;}
    if d>=finish {return 1.0;}
    return clamp((d-start)/max(finish-start,0.0001),0.0,1.0);
}
fn end_terrain_fog(input:MaterialInput)->f32 {
    let original=vanilla_fog(input.position);
    // End with a live boss commonly has an ENVIRONMENT fog clamp at 96m.
    // Exact runtime Frame does not expose the boss flag. Detect only the
    // short range, and use the controllable style; special effects keep the
    // entire original path. Keep boss-colored fog and start, retain 100%
    // opacity at a finite end, and keep native horizontal/height draw fade.
    let env=frame.fog_environment;
    let render=frame.fog_render;
    if !end_look_allowed() || end_visibility<=0.001 || !end_solid(input) ||
       env.y>96.01 || env.y<=env.x+0.01 || render.y<=render.x+0.01 {
        return original;
    }
    let reach=max(env.y,min(env.y*3.15,render.y*0.84));
    let extended=mix(env.y,reach,clamp(end_visibility,0.0,1.0));
    let distance=length(input.position);
    let coverage=max(length(input.position.xz),abs(input.position.y));
    let env_fog=end_native_ramp(distance,env.x,extended);
    let render_fog=end_native_ramp(coverage,render.x,render.y);
    return max(env_fog,render_fog);
}

// Separate opt-in End atmosphere arm. Preserve visible native islands:
// change only the transported radiance of actual opaque solid geometry.
// Existing depth/alpha, native far horizontal/vertical fade and actual
// material reflectance remain; no stars/sky sampled into this medium.
// Boss/special vision guard is the same as the proven V2 terrain path.
override end_dark_sky:bool=true;
override end_far_atmosphere:bool=false;
fn end_far_medium(input:MaterialInput, surface_radiance:vec3<f32>, legacy_radiance:vec3<f32>)->vec3<f32> {
    if !end_far_atmosphere || !end_concept_style || !end_dark_sky ||
       !end_look_allowed() || !end_solid(input) || end_visibility<=0.001 {
        return legacy_radiance;
    }
    let env=frame.fog_environment;
    let render=frame.fog_render;
    // Match the V2 short environmental range gate. A normal clear End or
    // disabled fog, other dimensions, fluids, emission and vision effects
    // keep their native/V2 behavior.
    if env.y>96.01 || env.y<=env.x+0.01 || render.y<=render.x+0.01 {
        return legacy_radiance;
    }
    let choice_strength=clamp(end_visibility,0.0,1.0);
    let reach=max(env.y,min(env.y*3.15,render.y*0.84));
    let extended=mix(env.y,reach,choice_strength);
    let medium_pivot=mix(env.x,extended,0.71);
    let medium_join=mix(env.x,extended,0.96);
    let d=length(input.position);
    if d<=medium_pivot { return legacy_radiance; }
    // At the pivot the existing display-space ramp yields real shaded
    // surface plus the local fog. Use that exact radiance as the initial
    // value of the sparse-medium tail. This is not a manufactured texture.
    let raw_fog=display_color(frame.fog_color);
    let pivot_fog=end_native_ramp(medium_pivot,env.x,extended);
    let initial=linear_color(mix(display_color(surface_radiance),raw_fog,pivot_fog));
    // A weak neutral/cool inscatter derived from the real native fog hue's
    // luminance. No black-hole color, screen sample or fake emissive haze.
    let scatter_level=clamp(luminance(raw_fog)*0.37,0.0,0.04);
    let scatter_radiance=linear_color(scatter_level*vec3<f32>(0.95,1.0,1.10));
    // Positive extinction coefficient, dense locally and gently falling
    // toward the sparse far medium (world distance, measured in blocks).
    // Integral of sigma_far + (sigma_near-sigma_far)*exp(-x/L).
    let range_m=d-medium_pivot;
    let sigma_near=clamp(2.2/max(extended-medium_pivot,8.0),0.015,0.08);
    let sigma_far=0.0032;
    let falloff_length=50.0;
    let optical_depth=sigma_far*range_m+
        (sigma_near-sigma_far)*falloff_length*(1.0-exp(-range_m/falloff_length));
    let native_coverage=max(length(input.position.xz),abs(input.position.y));
    let native_transmission=1.0-end_native_ramp(native_coverage,render.x,render.y);
    let transmission=exp(-optical_depth)*native_transmission;
    let transported=mix(scatter_radiance,initial,transmission);
    // C1 blend to the new integral, preserving every near-pixel byte path.
    // Strength zero is the exact earlier End; native render fade still wins
    // at its actual terminal distance (including real LOD distance).
    let transition=smoothstep(medium_pivot,medium_join,d)*choice_strength;
    return mix(legacy_radiance,transported,transition);
}

// Nether-only local lookdev. Independently opt in, never change the
// native animated lava sample or use a screen-wide grade.
const nether_local_light:f32=0.0;
const nether_optical_depth:f32=0.0;
fn nether_look_allowed()->bool {
    return frame.dimension == -1 && summit_quality>=2u &&
        frame.eye_in==0u && frame.in_water<=0.001 && frame.in_lava<=0.001 &&
        frame.blindness<0.001 && frame.darkness<0.001 && frame.night_vision<0.001;
}
fn nether_local_surface_light(input:MaterialInput,reflectance:vec3<f32>,
        old_light:vec3<f32>,colored:vec3<f32>,legacy:vec3<f32>)->vec3<f32> {
    let strength=clamp(nether_local_light,0.0,1.0);
    if strength<=0.0 || !nether_look_allowed() || !end_solid(input) {
        return legacy;
    }
    let level=clamp(input.light.x,0.0,1.0);
    // Separate the native static block-light band from the old ambient
    // and explicit colored moving/particle/mod light, preserving the
    // actual source hue. There is no emitter position/directional shadow
    // information in the scalar block-light input: do not invent any.
    let fog=display_color(frame.fog_color);
    let hue=fog/max(max(fog.r,max(fog.g,fog.b)),0.02);
    let old_ambient=mix(vec3<f32>(1.0),hue,0.55)*0.2*ambient_strength+darkest();
    let band=max(old_light-old_ambient-colored*block_light_strength*1.1,vec3<f32>(0.0));
    let peak=max(band.r,max(band.g,band.b));
    let actual_source=smoothstep(0.025,0.20,level);
    let extra=min(0.75*peak,min(0.18,0.44*pow(level,0.9)*(1.0-0.35*level)))*actual_source;
    // Source-relative response, no increase as level tends to zero; the
    // original surface pigment, native face tint and baked AO modulate
    // every term. Do not replace the actual engine color-grid result.
    var result=legacy+reflectance*(band/max(peak,0.0001))*extra*strength;
    // In low native block light, decouple a small share of the overly
    // camera-fog-colored diffuse ambient. The actual local vanilla light
    // map gives its spectrum; preserve equal surface luminance, not just
    // incident-light luminance (important for crimson pigments).
    let native=display_color(input.lightmap);
    let native_peak=max(native.r,max(native.g,native.b));
    let low=(1.0-smoothstep(0.025,0.20,level))*(1.0-smoothstep(0.001,0.035,length(colored)));
    if low>0.001 && native_peak>0.008 {
        let original=reflectance*old_ambient;
        let candidate=reflectance*native/max(native_peak,0.0001);
        let candidate_y=luminance(candidate);
        let ratio=luminance(original)/max(candidate_y,0.0001);
        if candidate_y>0.001 && ratio<=4.0 {
            let delta=candidate*ratio-original;
            let max_delta=max(abs(delta.r),max(abs(delta.g),abs(delta.b)));
            let correction=0.42*low*strength*min(1.0,0.055/max(max_delta,0.0001));
            result+=delta*correction;
        }
    }
    return max(result,vec3<f32>(0.0));
}
fn nether_transport_medium(input:MaterialInput,surface:vec3<f32>,
        legacy:vec3<f32>,amount:f32)->vec3<f32> {
    let strength=clamp(nether_optical_depth,0.0,1.0);
    let env=frame.fog_environment;
    let render=frame.fog_render;
    // Same actual biome color, original start/end, render cutoff and
    // vision. If fog is off or ranges differ, retain the native result.
    if strength<=0.0 || !nether_look_allowed() || amount<=0.0 || amount>=1.0 ||
       env.y>96.01 || env.y<=env.x+0.01 || render.y<=render.x+0.01 {
        return legacy;
    }
    let d=length(input.position);
    if d<=env.x {return legacy;}
    let x=clamp((d-env.x)/(env.y-env.x),0.0,1.0);
    let rd=max(length(input.position.xz),abs(input.position.y));
    let render_transmission=1.0-end_native_ramp(rd,render.x,render.y);
    let environment_transmission=exp(-0.42*x)*(1.0-smoothstep(0.72,1.0,x));
    let transmission=environment_transmission*render_transmission;
    // Beer-Lambert-like low-distance extinction with a smooth finite
    // terminal fade. Integrate true radiance and actual camera-biome
    // inscatter; no different color painted over distant geometry.
    let transported=mix(frame.fog_color,surface,transmission);
    // Native entities/particles retain their old fog in this renderer.
    // Bound each display-code correction to 14/255 before conversion,
    // conservatively limiting an ownership seam. All terrain including
    // lava and translucents uses the same optical law, exact alpha.
    let old_display=display_color(legacy);
    let delta=clamp(display_color(transported)-old_display,vec3<f32>(-0.055),vec3<f32>(0.055));
    return linear_color(old_display+delta*strength);
}

// R23j Nether Radiance. One private opt-in; original animated fluid source,
// UV/flow, alpha, position and normal remain exactly as R23h. Native static
// light band is stronger; this is not an invented lamp or global exposure.
override nether_radiance:f32=0.0;
fn nether_radiance_material(input:MaterialInput,reflectance:vec3<f32>,
        old_light:vec3<f32>,colored:vec3<f32>,legacy:vec3<f32>)->vec3<f32> {
    let strength=clamp(nether_radiance,0.0,1.0);
    if strength<=0.0 || !nether_look_allowed() || !end_solid(input) {return legacy;}
    let level=clamp(input.light.x,0.0,1.0);
    let fog=display_color(frame.fog_color);
    let hue=fog/max(max(fog.r,max(fog.g,fog.b)),0.02);
    let ambient=mix(vec3<f32>(1.0),hue,0.55)*0.2*ambient_strength+darkest();
    let band=max(old_light-ambient-colored*block_light_strength*1.1,vec3<f32>(0.0));
    let peak=max(band.r,max(band.g,band.b));
    // Stronger local response follows ACTUAL native light levels 0..15 and
    // the native color-grid hue. At level zero no added light, and nearby
    // texture/ambient occlusion still modulate the reflected irradiance.
    let gate=smoothstep(0.015,0.19,level);
    let extra=min(1.85*peak,min(0.52,0.76*pow(level,0.72)*(1.0-0.26*level)))*gate;
    let extra_rgb=reflectance*(band/max(peak,0.0001))*extra;
    // Slightly deepen unlit recesses without obscuring real colored sources.
    let shade_gate=(1.0-smoothstep(0.035,0.34,level))*
        (1.0-smoothstep(0.005,0.055,length(colored)));
    let shadow=reflectance*ambient*(0.12*shade_gate);
    return max(legacy+(extra_rgb-shadow)*strength,vec3<f32>(0.0));
}
fn nether_radiance_medium(input:MaterialInput,surface:vec3<f32>,legacy:vec3<f32>,amount:f32)->vec3<f32> {
    let strength=clamp(nether_radiance,0.0,1.0);
    // Emitters/fluids and translucent materials retain the exact old
    // medium. Their actual texture and UV mapping are not recolored.
    if strength<=0.0 || !nether_look_allowed() || !end_solid(input) || amount<=0.0 || amount>=1.0 {return legacy;}
    let env=frame.fog_environment;
    let render=frame.fog_render;
    if env.y>96.01 || env.y<=env.x+0.01 || render.y<=render.x+0.01 {return legacy;}
    let d=length(input.position);
    if d<=env.x {return legacy;}
    let x=clamp((d-env.x)/(env.y-env.x),0.0,1.0);
    // A clear near field, dense terminal biome medium. Same real biome
    // chromaticity and finite native far/height fading. No scene-wide tint.
    let cover=max(length(input.position.xz),abs(input.position.y));
    let transport=exp(-0.27*x)*(1.0-smoothstep(0.66,1.0,x))*
        (1.0-end_native_ramp(cover,render.x,render.y));
    let carried_radiance=mix(frame.fog_color,surface,transport);
    // Other native entities are not owned by this material stage; cap the
    // change to avoid a bloom-like matte seam along entity silhouettes.
    let before=display_color(legacy);
    let delta=clamp(display_color(carried_radiance)-before,vec3<f32>(-0.072),vec3<f32>(0.072));
    return linear_color(max(before+delta*strength,vec3<f32>(0.0)));
}
fn summit_surface(input: MaterialInput) -> Surface {
    let albedo = display_color(input.albedo.rgb);
    // `shaded_tint` (the biome colour with vanilla's face shade and ambient occlusion in it) comes
    // with the vertex for free; reading `tint`, `shade` or `ao` apart would make terrain take a
    // third again its memory, so the face shade is divided back out below instead.
    let vertex_tint = display_color(input.shaded_tint.rgb);
    let colored = display_color(input.colored_light);
    // Lava glows by itself.
    if input.fluid == 2u {
        return Surface(lava_surface(input));
    }
    if !mountains() {
        // The Nether and the End: no sun, so their own glow and the light of blocks; vanilla's
        // face shade stays in the tint, since nothing else shades the faces here.
        let light = underworld_light(input.position, input.light, colored);
        var color = albedo * vertex_tint * light;
        color = nether_local_surface_light(input,albedo*vertex_tint,light,colored,color);
        color = nether_radiance_material(input,albedo*vertex_tint,light,colored,color);
        if end_singularity && frame.dimension==1 {
            let axis = vec3<f32>(0.0,0.37935328,0.92525191);
            let lit = max(0.0,dot(input.normal,axis));
            let rim = 1.0-clamp(dot(input.normal,normalize(-input.position)),0.0,1.0);
            let tint = vec3<f32>(0.123,0.093,0.207)+vec3<f32>(0.28,0.136,0.058)*lit;
            color += albedo*vertex_tint*tint+vec3<f32>(0.087,0.046,0.068)*rim*rim*lit;
            if end_look_allowed() && end_surface_light>0.001 && end_solid(input) &&
               (input.tags&(END_STONE_TAG|END_OBSIDIAN_TAG))!=0u {
                let physical=end_terrain_light(input,albedo,vertex_tint,light);
                color=mix(color,physical,clamp(end_surface_light,0.0,1.0));
            }
        }
        color = max(color, albedo * vertex_tint * input.emission);
        color = mix(color, albedo * vertex_tint, frame.night_vision * 0.85);
        return Surface(vec4<f32>(linear_color(shoulder(color)), input.albedo.a));
    }
    if input.fluid == 1u {
        return Surface(water_surface(input));
    }

    let n=material_normal(input);
    let geometric=input.normal;
    let foliage = is_foliage(input.material);
    let bamboo_stem=input.material==MAT_BAMBOO_STEM;
    let grass_plant=input.material>=MAT_PLANT && input.material<=MAT_TALL_UPPER;
    let grass_receiver=grass_plant || (input.material==8u && input.normal.y>0.80);
    let grass_close=grass_detail && summit_quality>=4u && grass_receiver && frame.eye_in==0u && length(input.position)<18.0;
    let l = frame.light_direction;
    // Shape solar response only on terrestrial diffuse surfaces. Native water,
    // underwater camera, translucent/bright materials and night retain 068.
    let natural = frame.eye_in==0u && !input.translucent && input.emission<=0.001 &&
        (foliage || input.material==6u || input.material==7u || input.material==8u ||
        input.material==10u || input.material==11u || input.material==0u || bamboo_stem) &&
        dot(frame.sun_direction,l)>0.98;
    let natural_day = select(0.0, daylight()*(1.0-0.68*max(frame.rain,frame.thunder)), natural);
    let shaped = smoothstep(0.0,0.16,l.y)*natural_day;
    // The optional local look works only with genuine diffuse terrain and
    // daylight. The existing direct visibility controls where it can add
    // warmth, not the camera direction or a global exposure adjustment.
    let material_day=clamp(natural_light,0.0,1.0)*
        select(0.0,daylight()*smoothstep(0.012,0.10,l.y)*
        (1.0-0.68*max(frame.rain,frame.thunder)),
        natural && input.fluid==0u && frame.in_water<=0.001 && frame.in_lava<=0.001);
    let map_local=select(0.0,1.0-smoothstep(0.75,1.0,
        length(input.position)/max(frame.shadow_distance,1.0)),shadows && frame.has_shadow!=0u);

    // Optional lighting-only vegetation highlight control. Native leaves
    // have intrinsic high-frequency albedo/alpha features; this doesn't
    // filter their pixels or change alpha/geometry. Bamboo is explicitly
    // the native narrow stalk sprite, not boards, logs or fences.
    var vegetation_day=0.0;
    var vegetation_near=0.0;
    var vegetation_middle=0.0;
    if vegetation_softness>0.0 && natural && (foliage||bamboo_stem) &&
       input.fluid==0u && frame.in_water<=0.001 && frame.in_lava<=0.001 {
        vegetation_day=clamp(vegetation_softness,0.0,1.0)*
            daylight()*smoothstep(0.012,0.10,l.y)*
            (1.0-0.55*max(frame.rain,frame.thunder));
        let d=length(input.position);
        vegetation_near=vegetation_day*(1.0-smoothstep(24.0,68.0,d));
        vegetation_middle=vegetation_day*smoothstep(18.0,38.0,d)*
            (1.0-smoothstep(58.0,91.0,d));
    }

    // Optional solar-response balance only beyond the actual shadow map.
    // Terrain light remains a product of the local sky grid, real shadow/RT
    // visibility, cloud transmission and Lambert response, never a post veil.
    let far_terrain=foliage || input.material==6u || input.material==7u ||
        input.material==8u || input.material==10u || input.material==0u || bamboo_stem;
    var distant_balance=0.0;
    if distant_light_balance>0.0 && natural && far_terrain && input.fluid==0u &&
       frame.in_water<=0.001 && frame.in_lava<=0.001 && shaped>0.0 {
        let map_edge=select(0.0,frame.shadow_distance,shadows && frame.has_shadow!=0u);
        let begin=max(80.0,map_edge+0.5);
        let end=max(160.0,begin+56.0);
        let t=smoothstep(begin,end,length(input.position));
        distant_balance=clamp(distant_light_balance,0.0,1.0)*t;
    }

    var direct_visibility=0.0;

    // Direct light, eased in over the first few degrees so the terminator is soft. Never past
    // it: a face turned away from the sun, or grazed by it, can only be striped by its own
    // shadow (acne), so it gets none of the sun at all.
    let facing = dot(n, l);
    var ndl = max(facing, 0.0) * smoothstep(0.0, 0.2, facing);
    var tint_direct = vec3<f32>(1.0);
    // Light shining through leaves and grass toward the eye: they glow against a low sun.
    // Only foliage pays for it.
    var through = 0.0;
    if foliage {
        let to_eye = normalize(-input.position);
        through = pow(max(dot(to_eye, -l), 0.0), 4.0);
    }
    if input.material == MAT_LEAVES {
        // A leaf block is a cube: lit by its faces, plus what passes through it.
        let old_ndl=ndl*0.88+0.065+through*0.12;
        // Leaf pixels have both sun-facing cuticle and a finite transmitted
        // lobe. Leave silhouette/alpha untouched; no emissive foliage.
        let back=max(-dot(geometric,l),0.0);
        let leaf_ndl=ndl*0.94+0.12*sqrt(back)+0.11+0.15*through;
        ndl=mix(old_ndl,min(1.0,leaf_ndl),shaped);
        tint_direct = mix(vec3<f32>(1.0), vec3<f32>(0.91, 1.0, 0.78), through*0.80);
    } else if foliage {
        // Thin plants are lit from either side.
        ndl = 0.20 + 0.52 * abs(facing) + through * 0.27;
        ndl=mix(ndl, min(1.0,0.23+0.61*abs(facing)+0.27*through),shaped);
        tint_direct = mix(vec3<f32>(1.0), vec3<f32>(0.91, 1.0, 0.78), through*0.80);
    }
    // A separate material-ID wrap. Only shading normal and existing light
    // response change; geometry, alpha, normal-map lookup, shadow offset,
    // terrain sprite and set_surface remain exactly native.
    var leaf_wrap=0.0;
    var ambient_normal=n;
    if foliage_diffuse>0.0 && natural && foliage && input.fluid==0u &&
        frame.in_water<=0.001 && frame.in_lava<=0.001 {
        leaf_wrap=clamp(foliage_diffuse,0.0,1.0)*daylight()*
            smoothstep(0.012,0.12,l.y)*(1.0-smoothstep(42.0,82.0,length(input.position)))*
            (1.0-0.62*max(frame.rain,frame.thunder));
        if leaf_wrap>0.001 {
            // Slight upward lighting normal only; never used for geometry,
            // shadow lookup, vertex displacement or specular normals.
            let lifted=normalize(n+vec3<f32>(0.0,0.20*leaf_wrap,0.0));
            ambient_normal=lifted;
            let face=dot(lifted,l);
            let wrapped=clamp((face+0.20)/1.20,0.0,1.0);
            let wrapped_two=clamp((abs(face)+0.16)/1.16,0.0,1.0);
            let back=max(-dot(geometric,l),0.0);
            let leaves=clamp(0.085+0.82*wrapped+0.07*sqrt(back)+0.06*through,0.0,1.0);
            let plants=clamp(0.19+0.58*wrapped_two+0.18*through,0.0,1.0);
            ndl=mix(ndl,select(plants,leaves,input.material==MAT_LEAVES),leaf_wrap);
        }
    }

    var direct = vec3<f32>(0.0);
    if ndl > 0.0 && sun_strength > 0.0 {
        let offset = select(geometric, l, foliage && input.material != MAT_LEAVES);
        let slant = select(dot(geometric,l), 1.0, foliage && input.material != MAT_LEAVES);
        // Beyond the shadow map, the sky light says whether the sun reaches.
        let mapped = select(0.0,1.0-smoothstep(0.78,1.0,length(input.position)/max(frame.shadow_distance,1.0)),shadows && frame.has_shadow!=0u);
        let open = mix(smoothstep(0.72,1.0,input.light.y),smoothstep(0.035,0.34,input.light.y),mapped);
        // Blocked light needs neither PCF nor the projected cloud field.
        if open>0.006 && l.y>0.0 {
            // Sand, trunks, stone/steps and solid ground. Do not change
            // alpha vegetation, water, emission or unsupported normals.
            let contact_material=input.material==0u || (input.material>=5u && input.material<=8u) ||
                input.material==10u || input.material==11u;
            let solid_contact_refine=contact_material && !foliage && !bamboo_stem &&
                frame.eye_in==0u && dot(frame.sun_direction,l)>0.98 &&
                input.fluid==0u && !input.translucent && input.emission<=0.001 &&
                frame.in_water<=0.001 && frame.in_lava<=0.001 &&
                dot(geometric,geometric)>0.5 && dot(geometric,l)>0.18;
            var vis = sun_shadow(input.position,offset,slant,solid_contact_refine);
            if grass_close {vis=grass_shadow_visibility(input.position,offset,slant,vis);}
            if vis>0.003 {
                let passing = cloud_transmission(input.position);
                direct_visibility=vis*passing;
                let sunlight=direct_light()*tint_direct*(SUN_INTENSITY*sun_strength);
                let legacy=ndl*open*passing*vis;
                // Light-space shape: convert Lambert energy gently into the
                // inherited display-referred material shader, but preserve
                // linear coverage at geometry/cloud shadow boundaries.
                // No light exists when the genuine visibility is zero.
                let response=pow(clamp(ndl,0.0,1.0),0.70)*open*passing*vis;
                // Modest chromatic separation between the spectral sun and
                // sky-lit shade. Warmth scales with actual direct visibility
                // (and solar angle), never with screen position or elevation.
                let golden=0.30+0.70*sun_low();
                let warm=vec3<f32>(1.045+0.045*golden,1.0,0.87-0.08*golden);
                let natural_ground=foliage||input.material==8u||input.material==10u;
                let solar_gain=select(select(select(1.35,1.55,natural_ground),1.82,foliage),1.48,grass_close && grass_plant);
                // Remove only the extra artistic solar energy in the far
                // field; the legacy diffuse response and direct visibility
                // still light the actual top and side normals. No fake shadows.
                let far_gain=mix(solar_gain,1.0,distant_balance);
                let far_response=mix(response,legacy,distant_balance*0.42);
                let warm_sun=mix(vec3<f32>(1.0),warm,shaped*select(0.35,1.0,natural_ground)*(1.0-0.82*distant_balance));
                direct = sunlight*mix(legacy,far_response*far_gain,shaped)*warm_sun;
                // Actual sun-facing faces only; preserve the physical shadow
                // boundary and direct visibility. The small warmth adjustment
                // is luminance-normalized before a bounded 6% direct boost.
                let real_sun=material_day*map_local*
                    smoothstep(0.32,0.83,direct_visibility)*smoothstep(0.08,0.52,ndl);
                if real_sun>0.001 {
                    let daylight_warm=mix(vec3<f32>(1.045,1.0,0.90),
                        vec3<f32>(1.115,1.0,0.76),sun_low());
                    let warmed=direct*daylight_warm;
                    let normalized=warmed*luminance(direct)/max(0.001,luminance(warmed));
                    direct=mix(direct,normalized,real_sun)*(1.0+0.060*real_sun);
                }

                // Warm, translucent foliage accents from the actual solar
                // spectrum, *only* where real sunlight reaches this leaf.
                // Bounded near mapped geometry: not uniform canopy emissive
                // light, no additions to shadows, no post-screen haze.
                if summit_quality>=2u && foliage && shadows && frame.has_shadow!=0u &&
                   dot(frame.sun_direction,l)>0.98 && frame.sun_direction.y>0.025 {
                    let local_gate=smoothstep(0.30,0.92,mapped)*smoothstep(0.45,0.95,vis);
                    let day_gate=smoothstep(0.30,0.92,mapped)*smoothstep(0.20,0.85,vis);
                    let sunset=(1.0-smoothstep(0.07,0.37,l.y))*smoothstep(0.025,0.085,l.y);
                    let clear=1.0-smoothstep(0.10,0.63,max(frame.rain,frame.thunder));
                    let facing_back=smoothstep(0.02,0.75,-dot(geometric,l));
                    let forward_view=through*through;
                    // The actual leaf pixel's color constrains transmission.
                    // Existing alpha-tested geometry defines the shadow
                    // visibility, not a replacement planar glow mask.
                    let cuticle=0.63+0.37*smoothstep(0.12,0.70,luminance(albedo));
                    let foliage_scale=select(0.55,1.0,input.material==MAT_LEAVES);
                    let transmission=0.20*cuticle*foliage_scale*forward_view*facing_back*
                        sunset*clear*local_gate*open*passing;
                    // Sunlit leaf scatter is also visible at high sun, not
                    // just sunset. No extra rays: same geometric visibility.
                    let daylight_transmission=0.38*cuticle*foliage_scale*
                        (0.20+0.80*through)*facing_back*clear*day_gate*open*passing*shaped;
                    // Same actual mapped/RT/cloud-gated transmission; no
                    // second SSS term. Slightly restrain frontal scattering,
                    // at most 8% extra existing transmission at full backlight.
                    let scatter_scale=mix(1.0,0.88+0.20*facing_back,leaf_wrap);
                    direct += direct_light()*vec3<f32>(1.0,1.04,0.75)*
                        SUN_INTENSITY*sun_strength*(transmission+daylight_transmission)*scatter_scale;
                }
            }
        }
    }

    // Compress only the direct-light peaks on very bright vegetation
    // texels, not ambient light or intrinsic albedo. The actual shadow/RT
    // and cloud visibility remain; hidden or dark foliage isn't painted.
    // Narrow bamboo can show long bright stripe facets under strong sun:
    // attenuate those direct highlights without rotating actual normals.
    if vegetation_near>0.001 {
        let pigment=luminance(albedo*vertex_tint);
        let peak=smoothstep(0.24,0.65,pigment);
        let hit=smoothstep(0.14,0.78,direct_visibility)*
            smoothstep(0.04,0.50,ndl);
        let cap=select(0.06+0.22*peak,0.10+0.28*peak,bamboo_stem);
        direct*=1.0-vegetation_near*hit*cap;
    }

    let ambient=ambient_light(input.position,ambient_normal,input.light,colored);
    let canopy=forest_light(input,luminance(direct));
    // Open sky fill follows actual light grid, and a separate neutral-warm
    // lower hemisphere fill reads trunks/grass without introducing fog.
    // A cave or hard roof is not opened by the solar gain.
    let sky_access=smoothstep(0.025,0.80,input.light.y);
    // Shade remains cool, but never blue paint: the local albedo and
    // biome tint still determine the actual hue. Do not increase the
    // ground/ambient floor globally; make direct patches stand out.
    let reflected_sky=mix(vec3<f32>(0.11,0.19,0.28),vec3<f32>(0.21,0.32,0.42),0.5+0.5*n.y);
    let bounce=reflected_sky*sky_access*ambient_strength*shaped*
        (0.46+0.54*(1.0-direct_visibility))*select(0.68,1.0,foliage);
    // Retain the existing block-light contribution (no exposure or post tone
    // change). Extra local fill mostly acts in shady diffuse vegetation.
    // Only nearby real grass occluders can lower the diffuse fill. Existing
    // direct sun visibility stays separate. No painted ground patches.
    var grass_ao=1.0;
    if grass_close {grass_ao=ultra_rt_grass_contact(input.position,geometric,grass_plant);}
    // At far minification the sky still spans a hemisphere. This small
    // diffuse side fill is bounded by real sky access and weak direct
    // irradiance; it is zero in roofs/caves, at close range and at night.
    // It never changes the direct visibility or emissive/glowing blocks.
    let far_sky=vec3<f32>(0.040,0.046,0.052)*distant_balance*shaped*
        smoothstep(0.64,0.94,input.light.y)*
        (1.0-smoothstep(0.12,0.58,ndl))*clamp(ambient_strength,0.0,1.0);
    // Restrict the contrast improvement to existing artistic canopy fill
    // in geometrically shaded areas. Keep the native ambient sky, block
    // lights, contact, emission and actual shadow/RT visibility unmodified.
    let shade_shape=material_day*map_local*sky_access*
        (1.0-smoothstep(0.10,0.66,direct_visibility))*
        select(0.50,1.0,foliage||input.material==8u||input.material==10u);
    // Middle-distance canopy form follows the existing real mapped shadow,
    // not a random green mask. Small relief only from the artistic fill;
    // do not darken true ambient skylight, near foliage or distant haze.
    let mid_shadow=vegetation_middle*map_local*sky_access*
        (1.0-smoothstep(0.08,0.50,direct_visibility))*
        smoothstep(0.08,0.44,ndl)*select(0.0,0.55,foliage);
    let local_shade_shape=max(shade_shape,mid_shadow);
    var light=(ambient+canopy+bounce+far_sky)*grass_ao+direct;
    if local_shade_shape>0.001 {
        light=(ambient+(canopy+bounce)*(1.0-0.16*local_shade_shape)+far_sky)*grass_ao+direct;
    }
    // R23f: the diagnosed blue-grey mountain is genuine opaque snow,
    // not generic stone. Snow had been grouped with transparent ice/glass
    // and excluded from the existing natural sky fill. These real shaded,
    // exposed facets receive diffuse sky light in the same physical domain.
    // Do not change direct shadows, the old natural gate, ice, glass or water.
    let snow_distance=length(input.position);
    if input.material==MAT_SNOW && !input.translucent && input.fluid==0u &&
       summit_quality>=3u && frame.eye_in==0u && frame.in_water<=0.001 &&
       frame.in_lava<=0.001 && input.emission<=0.001 && frame.blindness<=0.001 &&
       frame.darkness<=0.001 && frame.night_vision<=0.001 &&
       dot(frame.sun_direction,l)>0.98 && snow_distance>72.0 {
        let reach=smoothstep(72.0,132.0,snow_distance)*(1.0-smoothstep(480.0,760.0,snow_distance));
        let snow_air=daylight()*smoothstep(0.02,0.30,frame.sun_direction.y)*
            smoothstep(0.45,0.94,input.light.y)*(1.0-smoothstep(0.18,0.82,direct_visibility))*
            (1.0-0.64*storm_strength())*reach;
        let upward=clamp(geometric.y,0.0,1.0);
        let sky_hue=atmosphere_sky_ambient();
        // Snow's high-albedo diffuse hemisphere, lateral sunlight-free faces
        // remain cool; upper slopes have more unobstructed sky hemisphere.
        let snow_sky=mix(vec3<f32>(0.120,0.160,0.190),vec3<f32>(0.180,0.220,0.250),upward);
        light+=snow_sky*mix(vec3<f32>(1.0),sky_hue,0.28)*snow_air*ambient_strength;
    }
    // R23 leaf-only canopy modelling. Interpolated native sky light and actual
    // day lighting distinguish exposed crowns from the depths. Do not add noise
    // to foliage or change textures, silhouettes, grass, shadows or block light.
    let crown_day=select(0.0,daylight()*smoothstep(0.015,0.19,l.y)
        *(1.0-0.38*storm_strength()),
        (input.material==MAT_LEAVES || input.material==MAT_VINE) && summit_quality>=2u && frame.eye_in==0u
        && input.emission<=0.001 && dot(l,frame.sun_direction)>0.98);
    if crown_day>0.001 {
        let sky_reach=smoothstep(0.53,0.99,input.light.y);
        let exposure=sky_reach*(0.52+0.48*clamp(geometric.y,0.0,1.0));
        let mapped_sun=clamp(direct_visibility,0.0,1.0);
        let crown=exposure*mapped_sun*smoothstep(0.08,0.68,ndl);
        let shelter=(1.0-exposure)*(1.0-0.74*mapped_sun);
        let fill=(canopy+bounce+far_sky)*grass_ao;
        light=max(vec3<f32>(0.0),light-fill*(0.33*shelter*crown_day)
            +direct*vec3<f32>(0.065,0.045,0.018)*(crown*crown_day));
    }
    // Keep the tint's biome colour and ambient occlusion, without vanilla's face shade:
    // the light above already shades each face by where it turns.
    let tint = vertex_tint / mix(1.0,face_shade(geometric),0.64);
    var diffuse = material_diffuse(input,albedo);
    var wet=0.0;
    // Apply wet absorption to diffuse substrate reflectance BEFORE lighting
    // and specular glints. Transparent glass, water/lava and emissive blocks
    // are never recolored. Alpha-cut foliage retains its original coverage.
    if !input.translucent && input.fluid==0u && input.emission<=0.001 && input.albedo.a>0.015 {
        wet=surface_wetness(input.material,input.position+frame.camera_position,geometric,input.light.y);
        if wet>0.001 {diffuse=display_color(linear_color(diffuse)*wet_absorption(input.material,wet));}
    }
    var reflectance=diffuse*tint;
    if (foliage||input.material==8u) && material_day>0.001 {
        reflectance=natural_green_reflectance(reflectance,material_day);
    }
    if crown_day>0.001 {
        // Only the most saturated green pigment; blended in luminance space.
        // Preserve original biome identity, texel shading, coverage and night.
        let excess=(reflectance.g-max(reflectance.r,reflectance.b))/max(0.10,luminance(reflectance));
        let y=luminance(reflectance);
        let soften=crown_day*(0.19+0.40*smoothstep(0.08,0.70,excess));
        // Chroma compression (not contrast reduction): a gently olive
        // neutral reference with equal luminance. Preserve openings/texture.
        let foliage_neutral=vec3<f32>(1.12,1.00,0.84);
        let neutral_reflectance=y*foliage_neutral/luminance(foliage_neutral);
        reflectance=mix(reflectance,neutral_reflectance,soften);
    }
    var color = reflectance * light;
    // Glowing blocks keep their own brightness whatever light is on them.
    color = max(color, albedo * vertex_tint * input.emission);
    // Night vision shows everything as if lit.
    color = mix(color, albedo * vertex_tint, frame.night_vision * 0.85);
    // Dry foliage and unclassified bamboo did not use micro-normal relief.
    // Only the existing wet specular contribution becomes softer at
    // close range, never a new light/reflection or second material sample.
    var glint=material_glint(input,n,direct,wet);
    if vegetation_near>0.001 && wet>0.001 {glint*=1.0-0.22*vegetation_near;}
    var shaded=linear_color(shoulder(color))+glint;
    // Native emissive tier and source intensity; isolate bright sprite texels
    // rather than making the whole wooden torch or lantern casing glow.
    if input.emission>=0.65 && input.light_source_tier>=2u && !input.translucent {
        let peak=max(albedo.r,max(albedo.g,albedo.b));
        let source=smoothstep(0.58,0.92,peak)*smoothstep(0.36,0.72,luminance(albedo));
        shaded+=linear_color(albedo*vertex_tint)*source*input.emission*1.45;
    }
    return Surface(vec4<f32>(shaded,input.albedo.a));
}

fn material_weather(input: MaterialInput, lit: vec4<f32>) -> vec4<f32> {
    let sand=select(0.0,1.0,input.material==5u);
    let stone_dust=select(0.0,0.44,input.material==6u);
    let sky_open=smoothstep(0.18,0.85,input.light.y);
    let cls=surface_class(input.material);
    let flat=input.normal.y>0.96 && !input.translucent && input.fluid==0u;
    let world=input.position+frame.camera_position;
    let held_water=wet_climate() && flat && cls>0u && input.light.y>0.965 && input.emission<=0.001;
    let solid_contact=!input.translucent && input.fluid==0u && !is_foliage(input.material);
    // 0.10 identifies non-pooling opaque terrain for RT contact. Existing class/dust encoding remains.
    var data=select(max(sand,stone_dust),0.0,wet_climate());
    if data<0.01 && solid_contact {data=0.10;}
    // Positive reserved snow receiver marker in the existing no-puddle
    // interval [0.055,0.24). Other readers retain their original classes.
    if input.material==MAT_SNOW && summit_quality>=3u && solid_contact &&
       input.emission<=0.001 && length(input.position)>72.0 &&
       abs(data-0.10)<0.005 {
        data=0.16;
    }
    var puddle=0.0;
    if held_water {
        puddle=basin_mask(world,cls)*smoothstep(0.95,0.997,input.light.y);
        data=pack_puddle(cls,puddle);
    }
    // Negative data exclusively tags true visible emissive surfaces for
    // bloom. It is not a pooling/dust or GI receiver marker.
    if input.fluid==2u && !input.translucent {set_surface(input.normal,0.0,-1.0);}
    if !input.translucent && input.fluid==0u {
        let tex=display_color(input.albedo.rgb);
        let source_peak=max(tex.r,max(tex.g,tex.b));
        let source_gate=smoothstep(0.58,0.92,source_peak)*smoothstep(0.36,0.72,luminance(tex));
        if input.emission>=0.65 && input.light_source_tier>=2u && source_gate>0.18 {data=-0.45;}
        set_surface(input.normal,sky_open,data);
    }
    var color=lit.rgb;
    // Broad wet absorption has already happened in summit_surface; do not
    // darken every lit pixel a second time or paint a global additive sheen.
    // The extra damp lip/core is strictly from the independently marked
    // exposed shallow basin; actual water optics are still a post effect.
    if clear_air() && held_water && puddle>0.0 {
        let damp_margin=smoothstep(0.025,0.40,puddle);
        let pool_core=smoothstep(0.38,0.84,puddle);
        color*=1.0-0.04*damp_margin-0.09*pool_core;
    }
    return vec4<f32>(color,lit.a);
}

fn material(input: MaterialInput) -> Surface {
    let lit = summit_surface(input);
    let result = Surface(material_weather(input,lit.color));
    let amount = end_terrain_fog(input);
    if frame.eye_in==1u && mountains() && frame.blindness<0.001 && frame.darkness<0.001 {
        // The composite integrates water absorption once. Retain the vanilla
        // medium only in proportion to the basic water setting.
        let original = mix(result.color.rgb,frame.fog_color,amount*(1.0-water_optics));
        return Surface(vec4<f32>(original,result.color.a));
    }
    if amount <= 0.0 { return result; }
    var sky_tint = display_color(frame.fog_color);
    var opacity = amount;
    if mountains() && frame.eye_in == 0u && frame.blindness < 0.001 && frame.darkness < 0.001 {
        let dir = normalize(input.position);
        // Let the ridge retain its colour up to the final fade. The old
        // all-white cap showed through tree crowns against dark clouds.
        // The actual directional clear-sky spectrum now covers the horizon
        // and zenith. Never brighten the foreground to match the sky.
        let gradient = atmosphere_clear_radiance(dir);
        let near_sky = mix(summit_band(dir),gradient,smoothstep(0.0,0.5,dir.y)*0.7);
        sky_tint = mix(near_sky,sky_tint,frame.rain*0.91);
        opacity = amount*amount*(1.0-0.60*smoothstep(0.0,0.15,dir.y));
    }
    let fogged = mix(display_color(result.color.rgb),sky_tint,opacity);
    let legacy_radiance=linear_color(fogged);
    let end_result=end_far_medium(input,result.color.rgb,legacy_radiance);
    let old_nether=nether_transport_medium(input,result.color.rgb,end_result,amount);
    return Surface(vec4<f32>(nether_radiance_medium(input,result.color.rgb,old_nether,amount),result.color.a));
}
