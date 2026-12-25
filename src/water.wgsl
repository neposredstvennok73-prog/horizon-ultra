// Water's surface for the material stage: waves, reflection, refraction and the sun's glint.
// Optional distant-only reflected radiance. Zero keeps the R12 optical path.
override far_water: f32 = 0.0;
// Restore only the actually resolved middle-scale water reflection.
override far_surface_detail: f32 = 0.0;
// Optional stronger resolved world-space water optics; zero is exactly R14.
override visible_waves: f32 = 0.0;
// Independent, optional physical water refinements. Both zero: R16.
override water_depth_refine: f32 = 0.0;
override water_ggx: f32 = 0.0;

// How much of a wave of `wavelength` blocks a pixel covering `footprint` blocks still shows:
// finer than about two pixels it can only alias, into moire and sparkle, so it fades out.
fn wave_detail(wavelength: f32, footprint: f32) -> f32 {
    return 1.0 - smoothstep(0.25 * wavelength, 0.5 * wavelength, footprint);
}

// Precision-safe 2D hash, 0..1, without the artifacts `fract(sin(..))` gets at large coordinates.
fn water_hash(p: vec2<f32>) -> f32 {
    var p3 = fract(vec3<f32>(p.x, p.y, p.x) * 0.1031);
    p3 += dot(p3, p3.yzx + vec3<f32>(33.33));
    return fract((p3.x + p3.y) * p3.z);
}

// The gradient of quintic-interpolated 2D value noise, smooth across cell borders.
fn water_noise_grad(p: vec2<f32>) -> vec2<f32> {
    let i = floor(p);
    let f = fract(p);
    let u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    let du = 30.0 * f * f * (f * (f - 2.0) + 1.0);
    let a = water_hash(i);
    let b = water_hash(i + vec2<f32>(1.0, 0.0));
    let c = water_hash(i + vec2<f32>(0.0, 1.0));
    let d = water_hash(i + vec2<f32>(1.0, 1.0));
    return du * (vec2<f32>(b - a, c - a) + (a - b - c + d) * u.yx);
}

fn rotate2(v: vec2<f32>, cs: vec2<f32>) -> vec2<f32> {
    return vec2<f32>(v.x * cs.x - v.y * cs.y, v.x * cs.y + v.y * cs.x);
}

// One octave of ripple: noise at `scale` cells per block, turned by `cs` (cos, sin) so the
// octaves don't share the block grid, drifting by `shift`.
fn water_ripple(xz: vec2<f32>, scale: f32, cs: vec2<f32>, shift: vec2<f32>) -> vec2<f32> {
    let g = water_noise_grad(rotate2(xz, cs) * scale + shift);
    return rotate2(g, vec2<f32>(cs.x, -cs.y));
}

// The wave's normal at world `xz`, from the slope of `water_wave` (its three swells, by their
// derivatives) plus three octaves of finer ripple that only bend the light. Each fades out
// where a pixel covers `footprint` blocks of surface, too many for its wavelength, and an
// octave faded out costs nothing.
fn water_ripple_drift(t:f32,velocity:vec2<f32>,cycles:f32)->vec2<f32> {
    let theta=t*0.00174532925199433*cycles;
    let spin=vec2<f32>(-velocity.y,velocity.x);
    return (velocity*sin(theta)+spin*(1.0-cos(theta)))/(0.00174532925199433*cycles);
}
fn water_normal(xz: vec2<f32>, t: f32, footprint: f32) -> vec3<f32> {
    if !water_waves {
        return vec3<f32>(0.0, 1.0, 0.0);
    }
    var slope = vec2<f32>(0.0);
    // The swells' wavelengths are 2 pi / |k|: 12.8, 9.6 and 7.4 blocks.
    let k1 = vec2<f32>(0.42, 0.25);
    let k2 = vec2<f32>(-0.31, 0.58);
    let k3 = vec2<f32>(0.67, -0.52);
    let w1=water_swell_phase(xz,t,k1,1.1,0.4);
    let w2=water_swell_phase(xz,t,k2,1.45,2.1);
    let w3=water_swell_phase(xz,t,k3,-1.85,4.8);
    let swell=w1.yz*(cos(w1.x)*0.225*wave_detail(12.8,footprint))
        +w2.yz*(cos(w2.x)*0.175*wave_detail(9.6,footprint))
        +w3.yz*(cos(w3.x)*0.10*wave_detail(7.4,footprint));
    // The surface sinks by `water_wave`, whose slope is `-swell`; tilted a little more than
    // the true surface, so the light shows the swell.
    slope -= swell*(WATER_AMPLITUDE*1.08);
    // Intermediate-scale non-periodic groups disrupt the uniform parallel
    // reflection ribbons. This is a surface normal only, not a screen blur.
    let mid=wave_detail(3.3,footprint);
    if summit_quality>0u && mid>0.0 {
        slope-=water_ripple(xz,0.61,vec2<f32>(0.61,0.7924),
            water_ripple_drift(t,vec2<f32>(0.18,-0.13),17.0))*0.036*mid;
    }
    // Value noise varies over about two cells: wavelengths 1.1, 0.54 and 0.27 blocks.
    let r1 = wave_detail(1.1, footprint);
    if r1 > 0.0 {
        slope -= water_ripple(xz, 1.8, vec2<f32>(0.8, 0.6), water_ripple_drift(t,vec2<f32>(0.55,-0.35),29.0)) * (0.045 * r1);
    }
    let r2 = wave_detail(0.54, footprint);
    if r2 > 0.0 {
        slope -= water_ripple(xz, 3.7, vec2<f32>(0.28, -0.96), water_ripple_drift(t,vec2<f32>(-0.45,0.70),43.0)) * (0.032 * r2);
    }
    let r3 = wave_detail(0.27, footprint);
    if r3 > 0.0 {
        slope -= water_ripple(xz, 7.5, vec2<f32>(-0.8, 0.6), water_ripple_drift(t,vec2<f32>(0.80,0.65),67.0)) * (0.016 * r3);
    }
    return normalize(vec3<f32>(slope.x, 1.0, slope.y));
}

// The distance from the camera of what lies at screen point `screen` with reversed `depth`.
fn distance_at(screen: vec2<f32>, depth: f32) -> f32 {
    if depth <= 0.0 {
        return 1e4;
    }
    let clip = vec4<f32>(screen.x * 2.0 - 1.0, 1.0 - screen.y * 2.0, depth, 1.0);
    let view = frame.projection_inverse * clip;
    return length(view.xyz / view.w);
}

// Reconstruct the actual camera-relative point represented by a depth texel.
// The sample UV below is the texel center, not the projected ray UV. This
// makes the later line-distance residual a real world-space confidence test.
fn water_reconstruct(uv:vec2<f32>, depth:f32)->vec3<f32> {
    let clip=vec4<f32>(uv*vec2<f32>(2.0,-2.0)+vec2<f32>(-1.0,1.0),depth,1.0);
    let vh=frame.projection_inverse*clip;
    let w=select(-max(abs(vh.w),0.000001),max(abs(vh.w),0.000001),vh.w>=0.0);
    return (frame.view_inverse*vec4<f32>(vh.xyz/w,1.0)).xyz;
}
fn water_texel(uv:vec2<f32>,size:vec2<f32>)->vec2<i32> {
    return clamp(vec2<i32>(uv*size),vec2<i32>(0),vec2<i32>(size)-vec2<i32>(1));
}
fn water_texel_uv(texel:vec2<i32>,size:vec2<f32>)->vec2<f32> {
    return (vec2<f32>(texel)+0.5)/size;
}
fn screen_of(q:vec3<f32>)->vec3<f32> {
    let clip=frame.projection*(frame.view*vec4<f32>(q,1.0));
    if clip.w<=0.01 {return vec3<f32>(-1.0);}
    let ndc=clip.xyz/clip.w;
    return vec3<f32>(ndc.x*0.5+0.5,0.5-ndc.y*0.5,ndc.z);
}
fn valid_water_screen(s:vec3<f32>)->bool {
    return all(s.xy>vec2<f32>(0.0)) && all(s.xy<vec2<f32>(1.0)) && s.z>=0.0 && s.z<=1.0;
}
// Perspective-correct ray travel for a linearly stepped screen position.
// (f is screen fraction; t fraction has homogeneous w correction.)
fn water_ray_fraction(f:f32,w0:f32,w1:f32)->f32 {
    return f*w0/max(0.00001,(1.0-f)*w1+f*w0);
}
fn screen_reflection(p:vec3<f32>,r:vec3<f32>,jitter:f32,fallback:vec3<f32>)->vec3<f32> {
    // A grazing ray across distant water has no stable local visibility in
    // the current frame. Don't convert undersampled shorelines to bands.
    if summit_quality==0u || r.y<=0.025 {return fallback;}
    let origin=p+r*0.065;
    let camera_distance=length(p);
    let near_fade=1.0-smoothstep(20.0,54.0,camera_distance);
    let grazing=smoothstep(0.025,0.19,r.y);
    let ray_weight=near_fade*grazing;
    if ray_weight<0.015 {return fallback;}
    let cap=select(select(22.0,32.0,summit_quality>=2u),44.0,summit_quality>=3u);
    let reach=cap*mix(0.65,1.0,grazing);
    let end=origin+r*reach;
    let w0=(frame.projection*(frame.view*vec4<f32>(origin,1.0))).w;
    let w1=(frame.projection*(frame.view*vec4<f32>(end,1.0))).w;
    if w0<=0.01 || w1<=0.01 {return fallback;}
    let start_screen=screen_of(origin);
    let end_screen=screen_of(end);
    if !valid_water_screen(start_screen) {return fallback;}
    let size=vec2<f32>(textureDimensions(opaque_color));
    let screen_span=length((end_screen.xy-start_screen.xy)*size);
    let steps_cap=select(select(8,13,summit_quality>=2u),select(18,24,summit_quality>=4u),summit_quality>=3u);
    let steps=clamp(i32(ceil(screen_span/5.5)),5,steps_cap);
    var previous_t=0.0;
    var front_seen=false;
    // Sample start as a real bracket rather than assuming an unoccluded ray origin.
    let start_depth=textureLoad(opaque_depth,water_texel(start_screen.xy,size),0);
    front_seen=start_depth<=0.0 || start_depth<=start_screen.z;
    for(var i=1;i<=steps;i++) {
        let fraction=f32(i)/f32(steps);
        let t=reach*water_ray_fraction(fraction,w0,w1);
        let q=origin+r*t;
        let s=screen_of(q);
        if !valid_water_screen(s) {break;}
        let texel=water_texel(s.xy,size);
        let scene_depth=textureLoad(opaque_depth,texel,0);
        let behind=scene_depth>0.0 && scene_depth>s.z;
        if behind && front_seen {
            // Only the first actual front-to-back crossing is admissible.
            // A failed validation must fall back, never march through the
            // foreground occluder and pick arbitrary scenery beyond it.
            var lo=previous_t;
            var hi=t;
            let refinements=select(select(4,5,summit_quality>=3u),6,summit_quality>=4u);
            for(var j=0;j<refinements;j++) {
                let mid=0.5*(lo+hi);
                let m=screen_of(origin+r*mid);
                if !valid_water_screen(m) {return fallback;}
                let mdepth=textureLoad(opaque_depth,water_texel(m.xy,size),0);
                if mdepth>0.0 && mdepth>m.z {hi=mid;} else {lo=mid;}
            }
            let h=screen_of(origin+r*hi);
            if !valid_water_screen(h) {return fallback;}
            let hit_texel=water_texel(h.xy,size);
            let hit_depth=textureLoad(opaque_depth,hit_texel,0);
            if hit_depth<=0.0 {return fallback;}
            let hit=water_reconstruct(water_texel_uv(hit_texel,size),hit_depth);
            let delta=hit-origin;
            let ray_t=dot(delta,r);
            if ray_t<=0.035 || ray_t>reach || hit.y<p.y-0.075 {return fallback;}
            let pixel_angle=2.0/max(1.0,abs(frame.projection[1][1])*size.y);
            let footprint=max(0.008,length(hit)*pixel_angle);
            let perpendicular=length(delta-r*ray_t);
            let along=abs(ray_t-hi);
            // Conservative physical hit depth and line error. This rejects
            // silhouettes where a depth sample jumps to another surface.
            let line_trust=1.0-smoothstep(0.040+footprint*0.75,0.115+footprint*1.65,perpendicular);
            let along_trust=1.0-smoothstep(0.12+footprint*1.2,0.36+footprint*3.2,along);
            let world_trust=line_trust*along_trust;
            if world_trust<0.012 {return fallback;}

            // Depth-coherent manual bilinear reconstruction from 2x2 actual
            // texels. Unlike nearest sampling, this avoids a staircase on
            // straight far walls, but never smears foreground over the hit.
            let pix=h.xy*size-0.5;
            let corner=vec2<i32>(floor(pix));
            let f=fract(pix);
            var weighted_color=vec3<f32>(0.0);
            var covered_weight=0.0;
            for(var tap=0;tap<4;tap++) {
                let offset=vec2<i32>(tap%2,tap/2);
                let cell=clamp(corner+offset,vec2<i32>(0),vec2<i32>(size)-vec2<i32>(1));
                let z=textureLoad(opaque_depth,cell,0);
                if z<=0.0 {continue;}
                let point=water_reconstruct(water_texel_uv(cell,size),z);
                let closeness=1.0-smoothstep(0.055+footprint*1.5,0.22+footprint*3.0,length(point-hit));
                let wxy=select(vec2<f32>(1.0)-f,f,offset==vec2<i32>(1));
                let weight=closeness*wxy.x*wxy.y;
                weighted_color+=textureLoad(opaque_color,cell,0).rgb*weight;
                covered_weight+=weight;
            }
            if covered_weight<0.10 {return fallback;}
            let uv_edge=min(h.xy,vec2<f32>(1.0)-h.xy);
            let edge=smoothstep(0.0,0.13,min(uv_edge.x,uv_edge.y));
            let far_fade=1.0-smoothstep(reach*0.53,reach,ray_t);
            let coverage=smoothstep(0.10,0.78,covered_weight);
            // A finite rough lobe reduces abrupt single-texel silhouette
            // decisions; only the reflected radiance is blended, never land/UI.
            let confidence=ray_weight*world_trust*edge*far_fade*coverage*0.78;
            return mix(fallback,weighted_color/covered_weight,confidence);
        }
        // If a ray emerges from behind an unrelated occluder, start the
        // next potential crossing only after observing a real front point.
        front_seen=!behind;
        previous_t=t;
    }
    return fallback;
}
fn rainfall_water_slope(world:vec2<f32>)->vec2<f32> {
    if frame.rain<0.015 {return vec2<f32>(0.0);}
    let cell=world/0.81;let id=floor(cell);let h=rain_hash(id);
    let d=(fract(cell)-(vec2<f32>(0.24)+h*0.52))*0.81;
    let dist=length(d);let phase=fract(weather_time()*1.32+h.x*7.2+h.y*2.4);
    let radius=0.03+phase*0.27;let width=0.018+phase*0.018;let z=(dist-radius)/width;
    let ring=exp(-z*z)*(1.0-phase)*(1.0-phase)*smoothstep(0.0,0.09,phase);
    return d/max(dist,0.001)*z*ring*frame.rain*min(1.0,ripple_amount)*0.095;
}
struct WaterBehind {
    point:vec3<f32>,
    color:vec3<f32>,
    path:f32,
    valid:bool,
}
fn water_background(p:vec3<f32>,uv:vec2<f32>,incident:vec3<f32>,geom:vec3<f32>,exiting:bool)->WaterBehind {
    let size=vec2<f32>(textureDimensions(opaque_color));
    let texel=water_texel(uv,size);
    let depth=textureLoad(opaque_depth,texel,0);
    let col=textureLoad(opaque_color,texel,0).rgb;
    if depth<=0.0 {return WaterBehind(p+incident*64.0,col,64.0,false);}
    let point=water_reconstruct(water_texel_uv(texel,size),depth);
    let delta=point-p;
    let dist=dot(delta,incident);
    let opposite=dot(delta,geom);
    let valid=dist>0.015 && opposite<0.12;
    // A surface texel may lie directly against another shape. Never
    // substitute land in front of the water or claim this is a lake floor.
    return WaterBehind(point,col,clamp(dist,0.0,64.0),valid);
}
fn water_bend(p:vec3<f32>,geom:vec3<f32>,ray:vec3<f32>,center:WaterBehind,footprint:f32)->WaterBehind {
    if summit_quality==0u || !center.valid || dot(ray,ray)<0.5 || abs(geom.y)<0.55 ||
       footprint>1.25 || abs(ray.y)<0.10 {return center;}
    let vertical=center.point.y-p.y;
    let travel=clamp(vertical/ray.y,0.0,42.0);
    if travel<0.025 {return center;}
    let guess=p+ray*travel;
    let screen=screen_of(guess);
    if !valid_water_screen(screen) {return center;}
    let bent=water_background(p,screen.xy,ray,geom,false);
    if !bent.valid {return center;}
    let delta=bent.point-p;
    let residual=length(delta-ray*dot(delta,ray));
    let vertical_error=abs(bent.point.y-center.point.y);
    let pixel_angle=2.0/max(1.0,abs(frame.projection[1][1])*frame.resolution.y);
    let texel=max(0.007,length(bent.point)*pixel_angle);
    let along_confidence=1.0-smoothstep(0.04+texel,0.24+texel*2.0,residual);
    let floor_confidence=1.0-smoothstep(0.17+abs(vertical)*0.20,0.65+abs(vertical)*0.40,vertical_error);
    let pixel_fade=1.0-smoothstep(0.25,1.25,footprint);
    let border=min(screen.xy,vec2<f32>(1.0)-screen.xy);
    let trust=along_confidence*floor_confidence*pixel_fade*smoothstep(0.0,0.035,min(border.x,border.y));
    // Keep the actual centre's bathymetry on failure. Only continuous
    // depth-coherent samples may replace the substrate's colour.
    if trust<0.02 {return center;}
    return WaterBehind(mix(center.point,bent.point,trust),mix(center.color,bent.color,trust),
        mix(center.path,clamp(dot(delta,ray),0.0,64.0),trust),true);
}
// Reconstruct only geometry actually present in opaque_depth/opaque_color.
// These are the engine's scene before translucent rendering, NOT a guessed
// lake floor or a volume texture. A known point below this local interface
// defines a slab thickness along the actual refracted direction. Keep the
// old path when this local approximation is unreliable (terrain silhouette,
// missing depth, non-water-side sample, or excessive ray residual).
fn water_refine_transmission(p:vec3<f32>,geom:vec3<f32>,ray:vec3<f32>,behind:WaterBehind,scatter:vec3<f32>,baseline:vec3<f32>,caustic_gain:f32,footprint:f32,weight:f32)->vec3<f32> {
    if weight<=0.001 || !behind.valid {return baseline;}
    let thickness=dot(p-behind.point,geom);
    let incidence=-dot(ray,geom);
    if thickness<=0.015 || incidence<=0.10 || dot(ray,ray)<0.5 {return baseline;}
    let delta=behind.point-p;
    let along=dot(delta,ray);
    if along<=0.015 {return baseline;}
    let residual=length(delta-ray*along);
    let trust=(1.0-smoothstep(0.28+footprint,1.8+footprint*2.0,residual))*smoothstep(0.015,0.080,thickness);
    if trust<=0.001 {return baseline;}
    let physical_path=clamp(thickness/incidence,0.0,64.0);
    var resolved=aquatic_mix(behind.color*caustic_gain,scatter,physical_path,water_clarity);
    // A small depth-coherent angular/texel footprint around the ACTUAL
    // recovered point. Rejected taps cannot borrow dry land, sky, separate
    // floor terraces or another silhouette. Integrate linear radiance AFTER
    // Beer-Lambert attenuation for each sample; never blur final screen RGB.
    // Only the unresolved mid-range surface pays the four real depth taps.
    if summit_quality>=2u && footprint>0.10 && footprint<1.6 {
        let projected=screen_of(behind.point);
        if valid_water_screen(projected) {
            let size=vec2<f32>(textureDimensions(opaque_color));
            let pixel=projected.xy*size-0.5;
            let corner=vec2<i32>(floor(pixel));
            let frac=fract(pixel);
            var sum=vec3<f32>(0.0);
            var support=0.0;
            for(var tap=0;tap<4;tap++) {
                let offset=vec2<i32>(tap%2,tap/2);
                let cell=clamp(corner+offset,vec2<i32>(0),vec2<i32>(size)-vec2<i32>(1));
                let z=textureLoad(opaque_depth,cell,0);
                if z<=0.0 {continue;}
                let q=water_reconstruct(water_texel_uv(cell,size),z);
                let t=dot(p-q,geom);
                if t<=0.015 || dot(q-p,ray)<=0.015 {continue;}
                let depth_match=1.0-smoothstep(0.08+0.20*footprint,0.35+0.45*footprint,abs(t-thickness));
                let position_match=1.0-smoothstep(0.08+0.50*footprint,0.35+1.25*footprint,length(q-behind.point));
                let wxy=select(vec2<f32>(1.0)-frac,frac,offset==vec2<i32>(1));
                let w=wxy.x*wxy.y*depth_match*position_match;
                let col=textureLoad(opaque_color,cell,0).rgb;
                let d=clamp(t/incidence,0.0,64.0);
                sum+=aquatic_mix(col*caustic_gain,scatter,d,water_clarity)*w;
                support+=w;
            }
            if support>0.10 {
                let support_fade=smoothstep(0.10,0.85,support)*smoothstep(0.10,0.28,footprint)*(1.0-smoothstep(0.92,1.6,footprint));
                resolved=mix(resolved,sum/support,0.45*support_fade);
            }
        }
    }
    return mix(baseline,resolved,clamp(weight*trust,0.0,1.0));
}
// GGX/Trowbridge-Reitz distribution and separable Smith masking-shadowing.
// Returns a direct-sun specular factor already multiplied by N.L, rather
// than a brightness overlay. Resolve the actual water normal, use exact
// dielectric Fresnel and a finite footprint roughness. The existing solar
// visibility and .38 radiance factor cap remain outside this function.
fn water_ggx_g1(c:f32,a2:f32)->f32 {
    let x=max(0.0001,c);
    return 2.0*x/max(0.0001,x+sqrt(a2+(1.0-a2)*x*x));
}
fn water_ggx_specular(n:vec3<f32>,v:vec3<f32>,l:vec3<f32>,footprint:f32)->f32 {
    let nv=dot(n,v);
    let nl=dot(n,l);
    if nv<=0.001 || nl<=0.001 || dot(v+l,v+l)<0.0001 {return 0.0;}
    let h=aquatic_unit(v+l);
    let nh=clamp(dot(n,h),0.0,1.0);
    let vh=clamp(dot(v,h),0.0,1.0);
    let alpha=clamp(mix(0.050,0.135,storm_strength())+0.105*smoothstep(0.10,1.05,footprint),0.050,0.24);
    let a2=alpha*alpha;
    let denominator=1.0+(a2-1.0)*nh*nh;
    let d=a2/max(0.0000001,3.14159265*denominator*denominator);
    let g=water_ggx_g1(nv,a2)*water_ggx_g1(nl,a2);
    let f=aquatic_fresnel(vh,WATER_ETA);
    return clamp(d*g*f/max(0.004,4.0*nv),0.0,0.38);
}
// Stable, low-frequency non-periodic swell groups, for sky reflection only.
// Keep the resolved physical wave and bathymetry used by geometry/RT/refraction.
// The two gradients are continuous across blocks and footprint-filtered; these
// are normal slopes (not painted streaks or screen-space noise).
// Resolve a subset of the existing middle-scale nonperiodic slopes at
// sensible incidence and pixel footprint. The existing normal carries all
// swells and refraction. Recover ONLY the intermediate noise lost in its
// far filtering, plus a gentle second non-periodic middle octave. This
// supplies a reflection normal; never changes traced geometry or shadows.
// Nonperiodic broad wave groups and shorter irregular ripples. No cosine
// band, screen noise, per-block pattern or displacement. Independent rotated
// value-noise gradients stay continuous across the world lattice and repeat
// only at the existing 3600-second clock wrap. Preserve physically resolvable
// wavelengths with wave_detail before adding their slopes. Steepness is
// bounded at shallow incidence so the old grazing-band fixes still hold.
fn water_visible_normal(world:vec3<f32>,base_n:vec3<f32>,footprint:f32,cosine:f32,weight:f32)->vec3<f32> {
    if weight<=0.001 || !water_waves {return base_n;}
    let w1=wave_detail(13.0,footprint);
    let w2=wave_detail(5.6,footprint);
    let w3=wave_detail(2.3,footprint);
    let w4=wave_detail(0.85,footprint);
    var slope=vec2<f32>(0.0);
    if w1>0.001 {
        slope+=water_ripple(world.xz,0.154,vec2<f32>(0.8645,0.5026),
            water_ripple_drift(frame.time,vec2<f32>(0.16,-0.095),7.0))*0.070*w1;
    }
    if w2>0.001 {
        slope-=water_ripple(world.xz,0.357,vec2<f32>(0.9400,-0.3412),
            water_ripple_drift(frame.time,vec2<f32>(-0.17,0.22),13.0))*0.106*w2;
    }
    if w3>0.001 {
        slope+=water_ripple(world.xz,0.870,vec2<f32>(-0.4212,0.9069),
            water_ripple_drift(frame.time,vec2<f32>(0.28,0.19),23.0))*0.087*w3;
    }
    if w4>0.001 {
        slope-=water_ripple(world.xz,2.353,vec2<f32>(0.2774,0.9608),
            water_ripple_drift(frame.time,vec2<f32>(-0.42,-0.29),37.0))*0.038*w4;
    }
    // Wave groups subtly vary in energy with the already existing storm
    // state, rather than imposing one repeated direction. The cap controls
    // the actual angle change, not screen colour or an artistic brightness.
    slope*=weight*mix(0.90,1.15,storm_strength());
    let cap=mix(0.045,0.160,smoothstep(0.10,0.34,cosine))*weight;
    slope*=min(1.0,cap/max(0.0001,length(slope)));
    return aquatic_unit(base_n+vec3<f32>(slope.x,0.0,slope.y));
}
fn water_mid_reflection_normal(world:vec3<f32>,optical_n:vec3<f32>,optical_keep:f32,footprint:f32,weight:f32)->vec3<f32> {
    if weight<=0.001 || !water_waves {return optical_n;}
    let k=max(0.0,0.52-optical_keep)*weight;
    let resolved_extra=weight*(1.0-smoothstep(0.55,0.85,optical_keep));
    if k<=0.001 && resolved_extra<=0.001 {return optical_n;}
    let w1=wave_detail(3.3,footprint);
    let w2=wave_detail(5.4,footprint);
    var slope=vec2<f32>(0.0);
    if w1>0.001 {
        slope-=water_ripple(world.xz,0.61,vec2<f32>(0.61,0.7924),
            water_ripple_drift(frame.time,vec2<f32>(0.18,-0.13),17.0))*0.036*w1*k;
    }
    if w2>0.001 {
        slope-=water_ripple(world.xz,0.37,vec2<f32>(0.88,-0.475),
            water_ripple_drift(frame.time,vec2<f32>(-0.11,0.16),13.0))*0.045*w2*resolved_extra;
    }
    slope*=min(1.0,0.035/max(0.0001,length(slope)));
    return aquatic_unit(optical_n+vec3<f32>(slope.x,0.0,slope.y));
}
fn water_far_sky_direction(world:vec3<f32>,incident:vec3<f32>,optical_n:vec3<f32>,base:vec3<f32>,footprint:f32,weight:f32)->vec3<f32> {
    if weight<=0.001 || !water_waves {return base;}
    let w1=wave_detail(11.5,footprint);
    let w2=wave_detail(26.0,footprint);
    var slope=vec2<f32>(0.0);
    if w1>0.001 {
        slope+=water_ripple(world.xz,0.174,vec2<f32>(0.9231,0.3846),
            water_ripple_drift(frame.time,vec2<f32>(0.11,-0.075),11.0))*0.028*w1;
    }
    if w2>0.001 {
        slope+=water_ripple(world.xz,0.077,vec2<f32>(0.7071,-0.7071),
            water_ripple_drift(frame.time,vec2<f32>(-0.060,0.095),7.0))*0.036*w2;
    }
    let slope_length=length(slope);
    slope*=min(1.0,0.055/max(0.0001,slope_length));
    let macro_n=aquatic_unit(optical_n+vec3<f32>(slope.x,0.0,slope.y));
    let rr=reflect(incident,macro_n);
    // Gently fall back at a downward-going perturbed ray. A sky ray always
    // remains in the upper hemisphere; no hard screen seam at horizon.
    let visible=smoothstep(-0.025,0.030,rr.y);
    let upper=aquatic_unit(vec3<f32>(rr.x,max(0.007,rr.y),rr.z));
    return aquatic_unit(mix(base,upper,weight*visible));
}
fn water_sky(world:vec3<f32>,d:vec3<f32>,far_weight:f32)->vec3<f32> {
    let r=aquatic_unit(vec3<f32>(d.x,max(0.007,d.y),d.z));
    let sky_mix=mix(display_color(frame.sky_color),atmosphere_clear_radiance(r),clamp(sky_style,0.0,1.0));
    var mirrored=linear_color(sky_mix*mix(0.74,0.98,daylight()));
    // Same curved shell as visible sky, no singular 1/r.y projection
    // or abrupt cloud threshold. Two coarse strata at high quality, one
    // otherwise; this is a reflection approximation, not a second sky march.
    if summit_quality>0u && cloud_amount>0.01 && cloud_cover>0.01 && world.y<cloud_altitude+BANK_HEIGHT {
        let lower=clamp((world.y-cloud_altitude)/BANK_HEIGHT,0.0,1.0);
        let remain=1.0-lower;
        let h=lower+0.40*remain;
        let cloud_at=world.xz+r.xz*atmosphere_shell_distance(world.y,cloud_altitude+BANK_HEIGHT*h,r.y);
        var rho=cloud_density(weather_coord(cloud_at,h),h,false);
        if summit_quality>=3u {
            let h2=lower+0.63*remain;
            let p2=world.xz+r.xz*atmosphere_shell_distance(world.y,cloud_altitude+BANK_HEIGHT*h2,r.y);
            rho=rho*0.66+cloud_density(weather_coord(p2,h2),h2,false)*0.34;
        }
        let optical=rho*cloud_depth*cloud_amount*remain;
        let coverage=(1.0-exp(-2.1*optical))*0.57;
        let cloud_light=mix(vec3<f32>(0.095,0.14,0.22),
            mix(vec3<f32>(0.57,0.65,0.74),atmosphere_sun_color()*0.79,0.34*sun_low()),daylight());
        var cov=coverage;
        var light=cloud_light;
        if far_weight>0.001 {
            // Reuse the existing two cloud-density samples. The reflected
            // ray really travels farther through a curved cloud slab at
            // grazing angle; bound that optical path to avoid a singular
            // horizon. No extra cloud march or hardware ray.
            let entry=atmosphere_shell_distance(world.y,cloud_altitude+BANK_HEIGHT*lower,r.y);
            let exit_t=atmosphere_shell_distance(world.y,cloud_altitude+BANK_HEIGHT,r.y);
            let slant=clamp((exit_t-entry)/max(1.0,BANK_HEIGHT*remain),1.0,2.8);
            let enhanced=(1.0-exp(-2.1*optical*slant))*0.82;
            cov=mix(coverage,enhanced,far_weight);
            // Coarse optical-density-dependent cloud underside: no fake
            // direct sunlight probe. Preserve same atmosphere and sun colors.
            let thick=smoothstep(0.16,0.75,rho);
            let body=mix(vec3<f32>(0.64,0.69,0.74),vec3<f32>(0.39,0.45,0.52),thick*0.78);
            let low_forward=sun_low()*smoothstep(0.12,0.72,dot(r,frame.sun_direction));
            let day_color=mix(body,atmosphere_sun_color()*0.76,0.27*low_forward);
            let reflected_cloud=mix(vec3<f32>(0.095,0.14,0.22),day_color,daylight());
            light=mix(cloud_light,reflected_cloud,far_weight);
        }
        mirrored=mix(mirrored,linear_color(light),cov);
    }
    return mirrored;
}
// Flowing vertical faces are not a horizontal lake with an arbitrary
// 48-block optical path. The native face ID identifies them exactly.
fn flow_plane(p:vec3<f32>,n:vec3<f32>)->vec2<f32>{
    return vec2<f32>(select(p.x,p.z,abs(n.x)>abs(n.z)),p.y);
}
fn fluid_loop_hash(p:vec2<f32>)->f32{
    return water_hash(p-floor(p/64.0)*64.0);
}
fn fluid_noise(q:vec2<f32>)->vec3<f32>{
    let i=floor(q);let f=fract(q);
    let u=f*f*f*(f*(f*6.0-15.0)+10.0);
    let du=30.0*f*f*(f*(f-2.0)+1.0);
    let a=fluid_loop_hash(i);let b=fluid_loop_hash(i+vec2<f32>(1.0,0.0));
    let c=fluid_loop_hash(i+vec2<f32>(0.0,1.0));let d=fluid_loop_hash(i+vec2<f32>(1.0,1.0));
    let k=a-b-c+d;
    return vec3<f32>(a+(b-a)*u.x+(c-a)*u.y+k*u.x*u.y,
        du*vec2<f32>(b-a+k*u.y,c-a+k*u.x));
}
fn water_side(input:MaterialInput)->vec4<f32>{
    let p=input.position;
    let world=vec3<f32>(frame.camera_block%vec3<i32>(3200))+frame.camera_fraction+p;
    let view=aquatic_unit(-p);let incident=-view;
    let geom=select(-input.normal,input.normal,dot(input.normal,view)>=0.0);
    let gc=clamp(dot(geom,view),0.0,1.0);
    let pixel_angle=2.0/max(1.0,abs(frame.projection[1][1])*frame.resolution.y);
    let footprint=length(p)*pixel_angle/max(0.075,gc);
    let time=weather_time();
    let face_axis=select(vec3<f32>(1.0,0.0,0.0),vec3<f32>(0.0,0.0,1.0),abs(geom.x)>abs(geom.z));
    let uv=flow_plane(world,geom);
    let a=fluid_noise(uv*vec2<f32>(2.8,0.74)+vec2<f32>(0.0,time*3.2));
    var grad=a.yz*vec2<f32>(0.085,0.035);
    if summit_quality>0u {
        let b=fluid_noise(uv*vec2<f32>(6.2,1.6)+vec2<f32>(23.0,time*6.4));
        grad+=b.yz*vec2<f32>(0.047,0.020);
    }
    let resolved=wave_detail(0.80,footprint)*smoothstep(0.025,0.26,gc);
    let n=aquatic_unit(geom+select(0.0,1.0,water_waves)*resolved*
        (face_axis*grad.x+vec3<f32>(0.0,grad.y,0.0)));
    let refracted=refract(incident,n,WATER_ETA);
    let f=aquatic_fresnel(clamp(dot(n,view),0.0,1.0),WATER_ETA);
    let bg=water_background(p,input.screen,incident,geom,false);
    // A raster depth buffer is the nearest OPAQUE obstacle, not a fluid exit;
    // bounded fallback is a thin-sheet approximation, not a measured thickness.
    
    // A vertical sheet can intersect interior voxel interfaces. The first
    // translucent back-hit is NOT a true liquid exit here. Use a continuous
    // finite thin-sheet approximation; real opaque depth still gates refraction.
    let path=clamp(0.42/max(0.45,abs(dot(refracted,geom))),0.32,0.95)*mix(0.92,1.08,a.x);
    var back=bg.color;
    let size=vec2<f32>(textureDimensions(opaque_color));
    let shift=screen_of(p+incident*max(0.25,path)+(refracted-incident)*min(path,0.75));
    // Only refract into a nearby screen texel with coherent real depth.
    // Invalid/out-of-screen/foreground/sky edges retain the original sample.
    if summit_quality>0u && bg.valid && valid_water_screen(shift) {
        let max_shift=vec2<f32>(4.0)/size;
        let displaced=input.screen+clamp(shift.xy-input.screen,-max_shift,max_shift)*resolved;
        let bent=water_background(p,displaced,incident,geom,false);
        let coherence=1.0-smoothstep(0.16+bg.path*0.04,0.70+bg.path*0.10,abs(bent.path-bg.path));
        if bent.valid {back=mix(back,bent.color,coherence*0.76);}
    }
    // Use actual opaque radiance behind the liquid as the dominant light.
    // Voxel vertex light and tint can jump per block; they must not shade
    // this vertical sheet as segmented cubes. The observed radiance remains
    // local and preserves roof darkness. Small real local light is allowed
    // only as a very low-energy specular contribution, no sky proxy.
    let ambient=linear_color(ambient_light(p,geom,input.light,display_color(input.colored_light)));
    let light=clamp(back,vec3<f32>(0.0),vec3<f32>(2.0));
    let tint=vec3<f32>(0.76,0.92,0.95);
    let trans=aquatic_transmission(path*0.72,water_clarity);
    let streak=smoothstep(0.45,0.91,a.x)*resolved;
    let through=back*trans;
    let scattering=light*tint*(vec3<f32>(1.0)-trans)*0.42;
    // Real nearby scene reflection, with no manufactured sky fallback and
    // no per-block tint. Use a low-energy directional reflection and the
    // continuous flowing streak rather than lighting each cubic cell.
    var mirror=light*0.45;
    if summit_quality>=2u {mirror=ultra_rt_reflect(p,geom,reflect(incident,n),mirror,16.0);}
    let reflection=clamp(f*0.52,0.015,0.21);
    let glimmer=(light*0.64+ambient*0.105)*(0.010+streak*0.39);
    let contact=ultra_flow_contact(p,geom)*0.11;
    let result=max(vec3<f32>(0.0),mix(through+scattering,mirror,reflection)+glimmer+light*contact);
    // All visible side fragments sample existing opaque color; no abrupt
    // alpha switch between interior voxels. Raster depth remains native.
    return vec4<f32>(result,1.0);

}

fn lava_surface(input:MaterialInput)->vec4<f32>{
    let pos=vec3<f32>(frame.camera_block%vec3<i32>(3200))+frame.camera_fraction+input.position;
    let side=input.face>=2u;
    let coord=select(pos.xz,flow_plane(pos,input.normal),side);
    let t=weather_time();
    let q=coord*select(vec2<f32>(1.10,1.10),vec2<f32>(1.90,0.68),side)+vec2<f32>(t*0.017777778,t*select(0.035555556,0.12444444,side));
    // Domain-warped continuous lava: viscous plates with narrow incandescent
    // fissures. All large pattern coordinates are world-space, never block UV.
    let warp=vec2<f32>(fluid_noise(q*0.55+vec2<f32>(17.0,8.0)).x,
        fluid_noise(q*0.55+vec2<f32>(31.0,12.0)).x)-0.5;
    let v=fluid_noise(q*1.55+warp*1.03).x;
    let plate=fluid_noise(q*0.94+vec2<f32>(3.0,11.0)).x;
    let grain=fluid_noise(q*5.0+vec2<f32>(19.0,31.0)).x;
    let vein=1.0-smoothstep(0.045,0.18,abs(v-0.52+0.07*(grain-0.5)));
    let fissure=(1.0-smoothstep(0.006,0.085,abs(v-0.52+0.06*(grain-0.5))))*smoothstep(0.13,0.89,grain);
    let tex=display_color(input.albedo.rgb);
    let sprite=mix(0.82,1.14,clamp(tex.g*0.70+luminance(tex)*0.30,0.0,1.0));
    let crust=vec3<f32>(0.18,0.018,0.004);
    let plate_color=vec3<f32>(1.20,0.185,0.012);
    let vein_color=vec3<f32>(1.78,0.36,0.022);
    let hot=vec3<f32>(2.42,0.85,0.064);
    let plate_heat=smoothstep(0.18,0.72,plate)*mix(0.65,1.0,grain);
    let molten=mix(mix(mix(crust,plate_color,plate_heat),vein_color,vein),hot,fissure*0.78);
    let legacy=input.albedo.rgb*input.shaded_tint.rgb*1.11;
    let radiance_out=select(mix(legacy*1.1,molten*sprite,0.60),mix(legacy*1.12,molten*sprite,0.68),summit_quality>0u);
    return vec4<f32>(max(radiance_out,vec3<f32>(0.0)),input.albedo.a);
}

fn water_surface(input: MaterialInput) -> vec4<f32> {
    if input.face>=2u && frame.eye_in==0u {return water_side(input);}
    let world=input.position+frame.camera_position;
    let to_eye=aquatic_unit(-input.position);
    let incident=-to_eye;
    let top=abs(input.normal.y)>0.50;
    let level=abs(input.normal.y)>0.999;
    // Orient the physical face towards the observer, including the actual
    // underside of the water-air interface. Normal must oppose incident.
    let geom=select(-input.normal,input.normal,dot(input.normal,to_eye)>=0.0);
    let exiting=frame.eye_in==1u;
    let dist=length(input.position);
    let geom_cos=clamp(dot(geom,to_eye),0.0,1.0);
    let pixel_angle=2.0/max(1.0,abs(frame.projection[1][1])*frame.resolution.y);
    let footprint=dist*pixel_angle/max(geom_cos,0.05);
    var n=geom;
    if top && water_waves {
        let wave=water_normal(world.xz,frame.time,footprint)-vec3<f32>(0.0,1.0,0.0);
        let capillary=aquatic_capillary(world.xz,footprint)*select(0.0,0.54,summit_quality>0u);
        let rain_slope=rainfall_water_slope(world.xz)*smoothstep(0.30,0.9,input.light.y)*wave_detail(0.52,footprint);
        let ripple=wave-vec3<f32>(capillary.x,0.0,capillary.y)+vec3<f32>(rain_slope.x,0.0,rain_slope.y);
        n=aquatic_unit(geom+ripple*sign(geom.y));
    }
    // Low-angle, distant normal/Fresnel filtering prevents alternating
    // high-reflectance troughs from being resolved as blue/white ribbons.
    let footprint_keep=1.0-smoothstep(0.16,1.55,footprint);
    let near_keep=1.0-smoothstep(20.0,100.0,dist);
    let grazing_keep=smoothstep(0.025,0.38,geom_cos);
    let optical_keep=select(1.0,mix(0.12,1.0,footprint_keep*near_keep*grazing_keep),top);
    let original_optical_n=aquatic_unit(mix(geom,n,optical_keep));
    let open=smoothstep(0.15,0.90,input.light.y);
    let up=vec3<f32>(0.0,1.0,0.0);
    let daylight_local=open*mix(0.10,1.0,daylight());
    // Sample real solar visibility at the water interface, not at an
    // opaque receiver below it. The existing shadow routine has native PCF
    // and the near optional RT visibility path. No post-surface marker.
    // A water surface is a poor receiver for shallow-angle raster shadow
    // map quantization: its broad untextured plane exposes long texel bands.
    // Fade low-confidence map shadows by real projected footprint and sun
    // elevation, then resolve actual nearby solid RT geometry once. Opaque
    // bottom/material shadows are untouched. No extra ray per pixel.
    let surface_ndl=max(0.02,frame.light_direction.y);
    let map_confidence=smoothstep(0.055,0.26,frame.light_direction.y)
        *smoothstep(0.045,0.27,geom_cos)*(1.0-smoothstep(0.38,1.3,footprint));
    var sun_vis=1.0;
    if shadows {
        let filtered_map=mix(1.0,sun_shadow_map_filtered(input.position,up,surface_ndl,1.42),map_confidence);
        sun_vis=ultra_rt_water_shadow(input.position,up,surface_ndl,filtered_map);
    }
    // Distant and middle open water only. Exact near (<6 blocks), underside,
    // cave/roof shadow and disabled waves paths retain original optics. At
    // low angle / huge footprint the strong mode fades smoothly, rather than
    // resurrecting R5 blue/white reflection ribbons. The physical normal
    // drives the actual Fresnel, screen/RT reflection and refraction rays.
    let visible_weight=select(0.0,clamp(visible_waves,0.0,1.0)
        *smoothstep(6.0,26.0,dist)*(1.0-smoothstep(82.0,140.0,dist))
        *smoothstep(0.060,0.22,geom_cos)*(1.0-smoothstep(0.90,2.3,footprint))
        *smoothstep(0.82,0.98,input.light.y)*smoothstep(0.62,0.94,sun_vis),
        top && geom.y>0.50 && !exiting && summit_quality>0u && water_waves);
    let optical_n=water_visible_normal(world,original_optical_n,footprint,geom_cos,visible_weight);
    let cos_i=clamp(mix(geom_cos,dot(optical_n,to_eye),select(1.0,mix(0.38,0.96,grazing_keep),top)),0.0,1.0);
    let eta=select(WATER_ETA,WATER_IOR,exiting);
    let reflected=reflect(incident,optical_n);
    let flat_r=reflect(incident,geom);
    let refracted=refract(incident,optical_n,eta);
    let fresnel=aquatic_fresnel(cos_i,eta);
    let center=water_background(input.position,input.screen,incident,geom,exiting);
    let through=water_bend(input.position,geom,refracted,center,footprint);
    let natural_sun=direct_light()*sun_strength;
    var cloud_vis=1.0;
    if top && summit_quality>0u && sun_vis>0.02 && frame.sun_direction.y>0.015 {
        cloud_vis=cloud_transmission(input.position);
    }
    let sun=natural_sun*sun_vis*cloud_vis;
    let ambient=ambient_light(input.position,up,input.light,display_color(input.colored_light));
    let tint=linear_color(display_color(input.shaded_tint.rgb));
    var scatter=aquatic_scatter(daylight_local,tint);
    scatter*=mix(0.71,1.0,open);
    // Local block lights do not appear as a luminous cyan transparent sheet.
    scatter+=linear_color(ambient)*0.028;
    // Water's diffuse in-scattering has a direct-solar and sky component.
    // Occlusion at the actual interface removes the former smoothly. The
    // reflected sky remains reflection, not a fake diffuse shadow decal;
    // the real bottom already owns its own material shadows.
    if !exiting && top && dot(frame.light_direction,frame.sun_direction)>0.98 {
        let solar_gate=smoothstep(0.025,0.205,frame.sun_direction.y)
            *daylight()*open*(1.0-0.78*storm_strength())
            *mix(0.18,1.0,near_keep*grazing_keep)
            *(1.0-smoothstep(0.45,1.7,footprint));
        let clear_vis=clamp(sun_vis*cloud_vis,0.0,1.0);
        let lost_direct=solar_gate*(1.0-clear_vis);
        scatter*=1.0-lost_direct*0.43;
        let lit_solar=linear_color(natural_sun)*vec3<f32>(0.020,0.044,0.064);
        scatter+=lit_solar*solar_gate*clear_vis;
    }

    if exiting {
        // The water-air interface is a Snell window (critical cosine .661).
        // No absorption is applied here to the camera's water path: the post
        // pass owns that once. Outside the window, the scene reflects the
        // interior (RT near geometry where available), never a fake bright sky.
        let basic=select(scatter,center.color,center.valid);
        let tir=dot(refracted,refracted)<0.01;
        var air=water_sky(world,select(up,refracted,!tir),0.0);
        if through.valid && dot(through.point-input.position,geom)<-0.020 {
            air=through.color;
        }
        let local_reflection=scatter*(0.70+0.30*smoothstep(0.1,0.8,open));
        var interior=local_reflection;
        if summit_quality>=2u && fresnel>0.08 && dot(geom,reflected)>0.04 {
            interior=ultra_rt_reflect(input.position,geom,reflected,local_reflection,18.0)*0.76+local_reflection*0.24;
        }
        let f=select(fresnel,1.0,tir);
        return vec4<f32>(mix(basic,mix(air,interior,f),water_optics),1.0);
    }
    // Preserve visible bottom colour in genuinely shallow water. Use actual
    // view-path length (or a conservative deep-water fallback for missing
    // geometry). Do not tint a 0.2-block depth as a pool of solid blue paint.
    let vertical=select(64.0,max(0.0,input.position.y-through.point.y),through.valid);
    // Only actual open-water top faces beyond normal near gameplay use this
    // option. No shadowed roof, side, underwater, or unbounded horizon work.
    let depth_refine_weight=select(0.0,clamp(water_depth_refine,0.0,1.0)
        *smoothstep(12.0,30.0,dist)*(1.0-smoothstep(100.0,150.0,dist))
        *smoothstep(0.08,0.26,geom_cos)*(1.0-smoothstep(1.0,2.0,footprint))
        *smoothstep(0.82,0.98,input.light.y)*smoothstep(0.62,0.94,sun_vis),
        top && geom.y>0.50 && !exiting && summit_quality>0u && through.valid);
    var caustic_gain=1.0;
    var transmitted=select(scatter,through.color,through.valid);
    if top && through.valid && summit_quality>=2u && vertical<8.0 && water_waves && water_optics>0.001 {
        let probe=aquatic_sun_probe(through.point,up);
        if probe.visibility>0.005 {
            let focus=aquatic_focus(probe.entry,probe.depth,footprint);
            let solar=probe.visibility*daylight()*cloud_transmission(through.point)*clamp(luminance(sun),0.0,1.0);
            let lit=smoothstep(0.10,0.85,solar)*(1.0-smoothstep(0.15,0.50,footprint));
            let strength=min(0.74,water_optics*lit*0.67);
            var actual_strength=strength;
            if depth_refine_weight>0.001 {
                // The occlusion-tested sunlight probe already proved a real
                // nearer fluid and visible solid receiver in both shadow maps.
                // Account for the incident sun's separate physical path in
                // water (Snell angle); camera-path attenuation remains below.
                // No added shadow probe or synthetic caustic on dry ground.
                let solar_water=refract(-frame.sun_direction,up,WATER_ETA);
                let solar_path=probe.depth/max(0.35,-solar_water.y);
                let solar_transmission=clamp(luminance(aquatic_transmission(solar_path,water_clarity)),0.0,1.0);
                actual_strength*=mix(1.0,solar_transmission,depth_refine_weight);
            }
            caustic_gain=mix(1.0,focus,actual_strength);
            transmitted*=caustic_gain;
        }
    }
    let path=select(48.0,through.path,through.valid);
    var color=aquatic_mix(transmitted,scatter,path,water_clarity);
    color=water_refine_transmission(input.position,geom,refracted,through,scatter,color,caustic_gain,footprint,depth_refine_weight);
    // Keep sky reflection subtle beneath cover; Fresnel remains physical on
    // open water. Full mirror sky alpha is zero, so the engine's vanilla
    // sky in that texture must NOT replace our spectral sky.
    let amount=fresnel*mix(0.34,1.0,smoothstep(0.15,0.86,open));
    let sky_valid=smoothstep(-0.035,0.065,reflected.y);
    let flat_up=aquatic_unit(vec3<f32>(flat_r.x,max(0.007,flat_r.y),flat_r.z));
    let sky_r=aquatic_unit(mix(flat_up,vec3<f32>(reflected.x,max(0.007,reflected.y),reflected.z),sky_valid));
    // Only distant open top water. Local roof/cave light, underside, close
    // shore optics and all real reflection rays/shadows retain R12. The
    // added variation belongs to the analytic reflected sky fallback only.
    let far_weight=select(0.0,clamp(far_water,0.0,1.0)*smoothstep(32.0,82.0,dist)
        *smoothstep(0.82,0.98,input.light.y)*smoothstep(0.45,0.92,sun_vis),top && geom.y>0.50 && !exiting && summit_quality>0u);
    // Middle-only angular detail. A resolved projected wave is needed, so
    // this vanishes before the shallow horizon and never creates distant
    // stripes. Skylight and actual interface visibility protect roof/cave.
    let mid_weight=select(0.0,clamp(far_surface_detail,0.0,1.0)
        *smoothstep(28.0,43.0,dist)*(1.0-smoothstep(75.0,110.0,dist))
        *smoothstep(0.18,0.42,geom_cos)*(1.0-smoothstep(0.35,0.80,footprint))
        *smoothstep(0.82,0.98,input.light.y)*smoothstep(0.45,0.92,sun_vis)
        *(1.0-clamp(visible_weight*1.35,0.0,1.0)),
        top && geom.y>0.50 && !exiting && summit_quality>0u && water_waves);
    let mid_n=water_mid_reflection_normal(world,optical_n,optical_keep,footprint,mid_weight);
    var mid_sky_r=sky_r;
    var surface_amount=amount;
    if mid_weight>0.001 && optical_keep<0.85 {
        let mid_r=reflect(incident,mid_n);
        let valid_mid=smoothstep(-0.035,0.065,mid_r.y);
        mid_sky_r=aquatic_unit(mix(flat_up,vec3<f32>(mid_r.x,max(0.007,mid_r.y),mid_r.z),valid_mid));
        let mid_cos=clamp(mix(geom_cos,dot(mid_n,to_eye),mix(0.38,0.96,grazing_keep)),0.0,1.0);
        let mid_f=aquatic_fresnel(mid_cos,eta);
        // Energy conservation: a little more reflected Fresnel means exactly
        // as much less transmitted contribution. No additive brightness.
        surface_amount=clamp(mid_f*mix(0.34,1.0,smoothstep(0.15,0.86,open)),0.0,1.0);
    }
    // R13 broad sky-only swell remains independently configurable. Use a
    // lower setting (.35) when comparing this middle-scale candidate.
    let far_sky_r=water_far_sky_direction(world,incident,mid_n,mid_sky_r,footprint,far_weight);
    var mirrored=water_sky(world,far_sky_r,far_weight);
    if reflections && level && frame.has_reflection==1u && abs(world.y-frame.water_plane)<0.21 {
        let uv=clamp(input.screen+optical_n.xz*0.012*footprint_keep,vec2<f32>(0.001),vec2<f32>(0.999));
        let edge=min(uv,vec2<f32>(1.0)-uv);
        let plane=textureSampleLevel(reflection,reflection_sampler,uv,0.0);
        let confidence=smoothstep(0.0,0.07,min(edge.x,edge.y))*clamp(plane.a,0.0,1.0);
        mirrored=mix(mirrored,plane.rgb,confidence);
    } else if screen_reflections && summit_quality>0u && top && amount>0.02 && reflected.y>0.025 {
        mirrored=screen_reflection(input.position,reflected,0.5,mirrored);
    }
    if top && amount>0.025 && reflected.y>0.006 {
        // One genuine hardware query remains the near off-screen reflection.
        // Blend smoothly toward the coarse radiance only at far grazing angles.
        var traced=ultra_rt_reflect(input.position,geom,reflected,mirrored,64.0);
        // Integrate a small, stable angular reflection lobe on Ultra+
        // close surfaces. No random screen-space sampling, no history ghost.
        // Low / distant water stay on a single query.
        if summit_quality>=3u && ultra_rt_enabled() && dist<30.0 && amount>0.06 && reflected.y>0.055 {
            let axis=select(vec3<f32>(0.0,1.0,0.0),vec3<f32>(1.0,0.0,0.0),abs(reflected.y)>0.92);
            let tx=aquatic_unit(cross(reflected,axis));
            let ty=cross(reflected,tx);
            let rough=mix(0.027,0.060,storm_strength())*(0.85+0.15*footprint_keep);
            let off=(tx*0.84+ty*0.54)*rough;
            let a=ultra_rt_reflect(input.position,geom,aquatic_unit(reflected+off),mirrored,64.0);
            let b=ultra_rt_reflect(input.position,geom,aquatic_unit(reflected-off),mirrored,64.0);
            let lobe=traced*0.48+(a+b)*0.26;
            let support=(1.0-smoothstep(20.0,30.0,dist))*smoothstep(0.055,0.20,reflected.y);
            traced=mix(traced,lobe,support);
        }
        let confidence=mix(0.52,0.90,near_keep)*smoothstep(0.006,0.13,reflected.y);
        mirrored=mix(mirrored,traced,confidence);
    }
    color=mix(color,mirrored,surface_amount);
    // Glint stays soft in unresolved waves, and only where solar light
    // actually reaches the surface. No additive display-space white strip.
    let h=aquatic_unit(frame.light_direction+to_eye);
    let shine=mix(260.0,98.0,storm_strength())/(1.0+70.0*footprint*footprint+1.4*visible_weight);
    let glint=pow(max(dot(optical_n,h),0.0),shine)*4.0*(shine+2.0)/392.0;
    let legacy_glint=min(glint*mix(0.18,0.62,sqrt(fresnel)),0.38);
    let ggx_weight=select(0.0,clamp(water_ggx,0.0,1.0)
        *smoothstep(10.0,28.0,dist)*(1.0-smoothstep(110.0,160.0,dist))
        *smoothstep(0.06,0.22,geom_cos)*(1.0-smoothstep(1.2,2.3,footprint))
        *smoothstep(0.82,0.98,input.light.y)*smoothstep(0.62,0.94,sun_vis)
        *smoothstep(0.015,0.10,frame.sun_direction.y),
        top && geom.y>0.50 && !exiting && summit_quality>0u && dot(frame.light_direction,frame.sun_direction)>0.98);
    var solar_specular=legacy_glint;
    if ggx_weight>0.001 {
        let ggx=water_ggx_specular(optical_n,to_eye,frame.light_direction,footprint);
        solar_specular=mix(legacy_glint,ggx,ggx_weight);
    }
    // Same genuine sun visibility, same energy cap; replacement lobe only.
    color+=linear_color(sun)*solar_specular*open;

    // Thin irregular shore foam only on actual near, shallow submerged
    // geometry and active waves. No offshore whitecaps or outlines painted
    // onto invalid depths; no foam on dry land or the underwater interface.
    if summit_quality>0u && top && through.valid && water_waves && vertical<0.62 && footprint<0.45 && dist<40.0 {
        let shallow=1.0-smoothstep(0.12,0.60,vertical);
        let cell=field(vec3<f32>(world.xz*0.15,0.37));
        let drifted=field(vec3<f32>(world.xz*0.78+cell.gb*0.13,0.51+0.06*sin(weather_time()*WEATHER_OMEGA*233.0)));
        let crest=1.0-water_wave(world.xz,frame.time);
        let shore_activity=smoothstep(0.47,0.88,crest)*mix(0.45,1.0,storm_strength());
        let broken=smoothstep(0.52,0.83,cell.r*0.35+drifted.g*0.65);
        let foam=shallow*broken*shore_activity*(1.0-smoothstep(0.12,0.45,footprint))*0.52*open;
        let pale=linear_color(vec3<f32>(0.71,0.77,0.75)*(ambient+sun*0.45));
        color=mix(color,pale,foam);
    }
    return vec4<f32>(max(color,vec3<f32>(0.0)),1.0);
}

