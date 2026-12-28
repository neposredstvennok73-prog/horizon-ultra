// Deterministic celestial sphere: no screen-space star texture, no camera lock.
// Daytime and day count are the actual world clock (not hourly wrapped frame.time).
override starlight: f32 = 1.0;
// Optional stable point-star ownership coverage, Overworld only.
// Preserve actual directional anchors/colours/density and original PSF.
override star_point_stability: f32 = 0.0;
// Opt-in compact pixel-integrated point contrast. Only existing individual stars.
// The atmosphere palette, unresolved dust, celestial schedule and legacy halo stay unchanged.
override star_point_radiance: f32 = 0.0;
override moonlight: f32 = 1.0;
override meteors: bool = true;
override aurora: bool = true;
override aurora_power: f32 = 1.0;
override water_optics: f32 = 1.0;
override end_singularity: bool = true;
override hole_size: f32 = 1.0;

const CELESTIAL_TAU: f32 = 6.283185307179586;

fn polar_hash(point: vec3<f32>) -> f32 {
    var a = fract(point * vec3<f32>(0.1031,0.11369,0.13787));
    a += dot(a,a.yzx + vec3<f32>(19.19));
    return fract((a.x+a.y)*a.z);
}

// Integer schedule and spatial seeds: exact reproducible 24-bit fractions.
// Multiplication modulo 2^32, mirrored by qa/celestial-forecast.py.
fn celestial_hash(x: u32) -> u32 {
    var h=x;
    h=(h^(h>>16u))*0x7feb352du;
    h=(h^(h>>15u))*0x846ca68bu;
    return h^(h>>16u);
}
fn celestial_random(seed: u32) -> f32 {
    return f32(celestial_hash(seed)>>8u)/16777216.0;
}
fn celestial_day_rand(salt: u32) -> f32 {
    return celestial_random(frame.day_count^salt);
}
fn celestial_direction(d: vec3<f32>) -> vec3<f32> {
    // End retains the old static field; Overworld rotates once per world day.
    if frame.dimension!=0 { return d; }
    let pole=normalize(vec3<f32>(0.12,0.27,0.955));
    let theta=-CELESTIAL_TAU*frame.day_time+0.73;
    let c=cos(theta); let s=sin(theta);
    return d*c+cross(pole,d)*s+pole*dot(pole,d)*(1.0-c);
}
fn galactic_offset(q:vec3<f32>) -> f32 {
    return dot(q,normalize(vec3<f32>(0.764,0.515,-0.389)))
          +0.065*(field(q*2.2+vec3<f32>(.53,.19,.92)).g-0.5);
}

// The sphere is populated with fixed 3D hash cells, not a screen-space grid.
// Normalizing each candidate gives it a true directional anchor; the candidate
// remains owned by exactly one cell. A zero-valued boundary window prevents hash
// seams even when an antialiased point lies very close to a face.
fn sparks(ray: vec3<f32>, basis: mat3x3<f32>, scale: f32, threshold: f32, halo_weight: f32) -> vec3<f32> {
    let origin=vec3<f32>(6.8,9.05,21.9);
    let p=ray*scale+origin;
    let cell=floor(p);
    let seed=polar_hash(cell);
    if seed<=threshold {return vec3<f32>(0.0);}
    let brightness=(seed-threshold)/(1.0-threshold);
    let r=fract(seed*vec3<f32>(137.643,343.985,712.785));
    let anchor=normalize(cell+0.5+(r-0.5)*0.52-origin);
    let ap=anchor*scale+origin;
    if any(floor(ap)!=cell) {return vec3<f32>(0.0);}
    // Exact projection-space coverage of a world-direction point. The fixed
    // star anchor is never snapped to pixels. Its antialias footprint is
    // evaluated against the camera projection, including corner foreshortening.
    let rv=vec3<f32>(dot(ray,basis[0]),dot(ray,basis[1]),dot(ray,basis[2]));
    let av=vec3<f32>(dot(anchor,basis[0]),dot(anchor,basis[1]),dot(anchor,basis[2]));
    if rv.z*av.z<=0.0 {return vec3<f32>(0.0);}
    let projection_scale=max(abs(vec2<f32>(frame.projection[0][0],frame.projection[1][1])),vec2<f32>(0.55));
    let pixel_extent=max(frame.resolution,vec2<f32>(256.0))*projection_scale*0.5;
    let delta_px=(av.xy/max(0.001,abs(av.z))-rv.xy/max(0.001,abs(rv.z)))*pixel_extent;
    let radius_px=length(delta_px);
    // Normalized compact Gaussian point spread. Approx 1.15–1.27 px FWHM.
    // Unit integrated energy reduces pixel-phase flicker; the short cutoff is
    // zero by 1.55 px. No broad floor or temporal jitter.
    let sigma=0.49+0.025*r.x+0.025*brightness;
    let core=exp(-0.5*dot(delta_px,delta_px)/(sigma*sigma))
        *(1.0-smoothstep(1.18,1.55,radius_px))/(CELESTIAL_TAU*sigma*sigma);
    let support=3.1/(max(256.0,frame.resolution.y)*projection_scale.y);
    let f=fract(p);
    let seam_dist=min(min(min(f.x,1.0-f.x),min(f.y,1.0-f.y)),min(f.z,1.0-f.z));
    let af=fract(ap);
    let anchor_margin=min(min(min(af.x,1.0-af.x),min(af.y,1.0-af.y)),min(af.z,1.0-af.z));
    let seam=smoothstep(0.0,min(0.10,support*scale*0.52),seam_dist)
        *smoothstep(0.0,0.07,anchor_margin);
    // Only the rare brightest primary stars have a faint short halo.
    // No halo on the medium/fine populations, nor a cross or lens flare.
    let rare=smoothstep(0.955,1.0,brightness)*halo_weight;
    let halo=rare*0.055*(1.0-smoothstep(0.85,2.05,radius_px));
    let color=mix(vec3<f32>(0.72,0.84,1.0),vec3<f32>(1.0,0.89,0.73),r.y*r.y);
    let neutral=mix(color,vec3<f32>(0.91,0.92,0.96),0.36+0.34*r.z);
    return neutral*(core+halo)*seam*(0.075+0.99*pow(brightness,2.25));
}
// Unit-integral compact optical approximation integrated over the actual pixel.
// This CDF is exact for a 1D Epanechnikov kernel. Separable pixel coverage
// preserves the summed point weight for any fractional projected position.
// It is local display-domain star contrast; the existing spectral sky and
// final tonemap still own output radiometry.
fn stellar_point_cdf(x:f32,width:f32)->f32{
    let t=clamp(x/width,-1.0,1.0);
    return 0.5+0.75*t-0.25*t*t*t;
}
fn stellar_pixel_integral(delta:vec2<f32>,width:f32)->f32{
    let px=max(0.0,stellar_point_cdf(delta.x+0.5,width)-stellar_point_cdf(delta.x-0.5,width));
    let py=max(0.0,stellar_point_cdf(delta.y+0.5,width)-stellar_point_cdf(delta.y-0.5,width));
    return px*py;
}
// Evaluate one original hash cell's real directional point. Its anchor
// remains owned by exactly its original cell. The camera transform/PSF
// matches sparks(); no screen-space twinkle, larger halo, or new stars.
fn stellar_owned_cell(cell:vec3<f32>,origin:vec3<f32>,basis:mat3x3<f32>,
    scale:f32,threshold:f32,halo_weight:f32,ray_view:vec3<f32>,
    pixel_extent:vec2<f32>)->vec3<f32>{
    let seed=polar_hash(cell);
    if seed<=threshold {return vec3<f32>(0.0);}
    let brightness=(seed-threshold)/(1.0-threshold);
    let r=fract(seed*vec3<f32>(137.643,343.985,712.785));
    let anchor=normalize(cell+0.5+(r-0.5)*0.52-origin);
    let ap=anchor*scale+origin;
    if any(floor(ap)!=cell) {return vec3<f32>(0.0);}
    let av=vec3<f32>(dot(anchor,basis[0]),dot(anchor,basis[1]),dot(anchor,basis[2]));
    if ray_view.z*av.z<=0.0 {return vec3<f32>(0.0);}
    let delta_px=(av.xy/max(0.001,abs(av.z))-ray_view.xy/max(0.001,abs(ray_view.z)))*pixel_extent;
    let radius_px=length(delta_px);
    if radius_px>2.05 {return vec3<f32>(0.0);}
    let sigma=0.49+0.025*r.x+0.025*brightness;
    let core=exp(-0.5*dot(delta_px,delta_px)/(sigma*sigma))
        *(1.0-smoothstep(1.18,1.55,radius_px))/(CELESTIAL_TAU*sigma*sigma);
    let rare=smoothstep(0.955,1.0,brightness)*halo_weight;
    let halo=rare*0.055*(1.0-smoothstep(0.85,2.05,radius_px));
    let color=mix(vec3<f32>(0.72,0.84,1.0),vec3<f32>(1.0,0.89,0.73),r.y*r.y);
    let neutral=mix(color,vec3<f32>(0.91,0.92,0.96),0.36+0.34*r.z);
    var shaped_core=core;
    let point_strength=clamp(star_point_radiance,0.0,1.0);
    if point_strength>0.0 {
        // Same original world anchors and spectral color. Support fits the
        // existing neighbor bound: <=sqrt(2)*1.08 for non-primary, and
        // <=sqrt(2)*1.20 for primary stars (whose legacy halo reaches 2.05).
        let primary=select(0.0,1.0,halo_weight>0.0);
        let width=mix(0.54,0.58,brightness)+0.12*primary;
        let integrated=stellar_pixel_integral(delta_px,width);
        // Relative magnitudes remain ordered. The faint population stays
        // close to legacy; truly bright points receive most of the gain.
        // The halo, dust, moon, meteors, background and output cap are not lifted.
        let rank=smoothstep(0.12,0.95,brightness);
        let gain=1.0+point_strength*mix(0.10,mix(1.20,2.60,primary),rank);
        shaped_core=mix(core,integrated,point_strength)*gain;
    }
    return neutral*(shaped_core+halo)*(0.075+0.99*pow(brightness,2.25));
}

fn stellar_sample(ray:vec3<f32>,basis:mat3x3<f32>,scale:f32,threshold:f32,halo_weight:f32)->vec3<f32>{
    let requested_stability=max(star_point_stability,star_point_radiance);
    if requested_stability<=0.0 || frame.dimension!=0 || summit_quality<2u ||
       frame.eye_in!=0u || frame.in_water>0.001 || frame.in_lava>0.001 ||
       frame.night_vision>0.001 || frame.blindness>0.001 || frame.darkness>0.001 {
        return sparks(ray,basis,scale,threshold,halo_weight);
    }
    let projection_scale=max(abs(vec2<f32>(frame.projection[0][0],frame.projection[1][1])),vec2<f32>(0.55));
    let pixel_extent=max(frame.resolution,vec2<f32>(256.0))*projection_scale*0.5;
    // Normalizing a projected ray (x,y,+/-1) is <=1-Lipschitz; the
    // maximum angular support in grid units is bounded by this radius.
    let support_px=select(1.55,2.05,halo_weight>0.0);
    let reach=scale*support_px/max(1.0,min(pixel_extent.x,pixel_extent.y));
    // At a very coarse frame/fisheye, a support can exceed one cell.
    // Soft-fade to the existing sampler before that limit, rather than
    // silently truncating farther neighbors or doubling their cost.
    var strength=clamp(requested_stability,0.0,1.0)*(1.0-smoothstep(0.75,0.95,reach));
    if strength<=0.00001 {return sparks(ray,basis,scale,threshold,halo_weight);}
    let origin=vec3<f32>(6.8,9.05,21.9);
    let p=ray*scale+origin;
    let cell=floor(p);
    let ray_view=vec3<f32>(dot(ray,basis[0]),dot(ray,basis[1]),dot(ray,basis[2]));
    // Existing projected singularity clamp .001 is not a true projective
    // mapping near the camera plane; preserve original there.
    strength*=smoothstep(0.025,0.05,abs(ray_view.z));
    if strength<=0.00001 {return sparks(ray,basis,scale,threshold,halo_weight);}
    let bound=reach+0.00002;
    var sum=vec3<f32>(0.0);
    // Each original owner cell at most once; cheap cell-AABB support gate
    // avoids shading any direction whose original point cannot cover ray.
    for(var z=-1;z<=1;z++){
        for(var y=-1;y<=1;y++){
            for(var x=-1;x<=1;x++){
                let q=cell+vec3<f32>(f32(x),f32(y),f32(z));
                let delta=max(max(q-p,p-(q+vec3<f32>(1.0))),vec3<f32>(0.0));
                if dot(delta,delta)>bound*bound {continue;}
                sum+=stellar_owned_cell(q,origin,basis,scale,threshold,halo_weight,ray_view,pixel_extent);
            }
        }
    }
    if strength>=0.99999 {return sum;}
    return mix(sparks(ray,basis,scale,threshold,halo_weight),sum,strength);
}

fn star_field(d: vec3<f32>) -> vec3<f32> {
    let q=celestial_direction(d);
    let lane=exp(-abs(galactic_offset(q))*10.4);
    let right=celestial_direction(normalize(frame.view_inverse[0].xyz));
    let up=celestial_direction(normalize(frame.view_inverse[1].xyz));
    let back=celestial_direction(normalize(frame.view_inverse[2].xyz));
    let basis=mat3x3<f32>(right,up,back);
    // Bright stars are scarce; the high-frequency populations fill out the
    // naked-eye sky with more tiny, dim points, especially the galactic band.
    var c=stellar_sample(q,basis,54.0,0.946,1.0)*1.10;
    if summit_quality>0u { c+=stellar_sample(q.zxy,mat3x3<f32>(right.zxy,up.zxy,back.zxy),95.0,0.936,0.0)*0.62; }
    if summit_quality>=2u { c+=stellar_sample(-q.yzx,mat3x3<f32>(-right.yzx,-up.yzx,-back.yzx),148.0,0.935-0.075*lane,0.0)*0.36; }
    if summit_quality>=4u { c+=stellar_sample(q.yzx,mat3x3<f32>(right.yzx,up.yzx,back.yzx),192.0,0.965-0.115*lane,0.0)*0.22; }
    return min(c,vec3<f32>(1.45));
}
fn galactic_dust(d: vec3<f32>) -> vec3<f32> {
    let q=celestial_direction(d);
    let a=field(q*1.15+vec3<f32>(0.14,0.36,0.18));
    let b=field(q*5.4+a.grb*0.14);
    let across=galactic_offset(q);
    // A broad low-level unresolved star haze, narrower bright bulges, irregular
    // intervening dust and the separately resolved point stars in star_field.
    let broad=exp(-abs(across)*8.2);
    let knots=exp(-abs(across)*16.0);
    let structure=smoothstep(0.31,0.79,0.41*a.r+0.18*a.g+0.29*b.g+0.12*b.a);
    let dust_lane=1.0-0.88*exp(-abs(across+0.064*(a.r-0.5)+0.042*(b.g-0.5))*92.0);
    var fine=0.85;
    if summit_quality>=2u {fine=0.53+0.84*field(q*17.0+vec3<f32>(.29,.13,.55)).a;}
    let dust=mix(vec3<f32>(0.054,0.070,0.104),vec3<f32>(0.135,0.122,0.145),a.b);
    return dust*fine*(0.15*broad+1.04*knots*structure*dust_lane);
}

fn celestial_clear_night() -> f32 {
    return (1.0-smoothstep(-0.23,-0.10,frame.sun_direction.y))
        *(1.0-smoothstep(0.02,0.28,max(frame.rain,frame.thunder)));
}

// Rare one-off meteor on about one in eight world days. Flight lasts about
// 1.3–2.0 s at full 20 TPS. No dependence on hourly host clock or camera movement.
fn meteor(d: vec3<f32>) -> vec3<f32> {
    if !meteors || frame.dimension!=0 || celestial_day_rand(0x4d74f621u)>=0.125 { return vec3<f32>(0.0); }
    let night=celestial_clear_night();
    if night<=0.002 {return vec3<f32>(0.0);}
    let peak=0.61+0.27*celestial_day_rand(0x8d923ea1u);
    let duration=0.0011+0.00055*celestial_day_rand(0x79bd39b7u);
    let age=(frame.day_time-peak)/duration+0.5;
    if age<=0.0 || age>=1.0 {return vec3<f32>(0.0);}
    let bearing=CELESTIAL_TAU*celestial_day_rand(0x38a4ddf0u);
    let alt=(32.0+34.0*celestial_day_rand(0x8ac32331u))*0.0174532925199433;
    let along=vec3<f32>(cos(bearing),0.0,-sin(bearing));
    let center=vec3<f32>(sin(bearing)*cos(alt),sin(alt),cos(bearing)*cos(alt));
    let vertical=cross(center,along);
    let facing=dot(d,center);
    if facing<0.87 {return vec3<f32>(0.0);}
    let uv=vec2<f32>(dot(d,along),dot(d,vertical))/facing;
    let tangent=normalize(vec2<f32>(1.0,-0.33-0.42*celestial_day_rand(0x829fa2d1u)));
    let side=dot(uv,vec2<f32>(-tangent.y,tangent.x));
    let ahead=dot(uv,tangent);
    let trail=(age-0.5)*0.36-ahead;
    let width=clamp(1.45/(max(256.0,frame.resolution.y)*max(.55,frame.projection[1][1])),0.00115,0.0031);
    let taper=1.0-smoothstep(0.02,0.12,trail);
    let line=side/(width*(0.55+0.45*taper));
    let core=exp2(-line*line);
    let tail=(core+0.10*exp(-abs(side)*420.0))*exp(-max(trail,0.0)*18.5)
        *smoothstep(-0.002,0.0025,trail)*taper;
    let head=exp(-length(vec2<f32>(side,trail))*350.0);
    let envelope=smoothstep(0.0,0.19,age)*(1.0-smoothstep(0.68,1.0,age));
    return (vec3<f32>(0.81,0.91,1.0)*tail*1.85+vec3<f32>(1.0,0.92,0.73)*head*2.65)*envelope*night;
}

fn aurora_cell(cell:vec2<i32>) -> f32 {
    let seed=bitcast<u32>(cell.x)*0x9e3779b9u ^ bitcast<u32>(cell.y)*0x85ebca6bu ^ frame.day_count*0xc2b2ae35u ^ 0x9f1dc3e1u;
    return celestial_random(seed);
}
fn aurora_field(xz: vec2<f32>) -> f32 {
    let p=xz/1024.0; let cell=vec2<i32>(floor(p));
    let f=fract(p); let s=f*f*(3.0-2.0*f);
    let a=mix(aurora_cell(cell),aurora_cell(cell+vec2<i32>(1,0)),s.x);
    let b=mix(aurora_cell(cell+vec2<i32>(0,1)),aurora_cell(cell+vec2<i32>(1,1)),s.x);
    return mix(a,b,s.y);
}
fn aurora_event() -> f32 {
    if !aurora || aurora_power<=0.0 || frame.dimension!=0 || frame.precipitation!=2u ||
        frame.temperature>=0.20 || frame.downfall<=0.10 || celestial_day_rand(0x2057bca1u)>=0.20 {
        return 0.0;
    }
    let center=0.70+0.12*celestial_day_rand(0xe39a2d10u);
    let halfwidth=0.075+0.045*celestial_day_rand(0xf79d2e11u);
    let envelope=1.0-smoothstep(0.32,1.0,abs(frame.day_time-center)/halfwidth);
    let spatial=smoothstep(0.26,0.70,aurora_field(frame.camera_position.xz));
    let cold=1.0-smoothstep(0.10,0.20,frame.temperature);
    let wet=smoothstep(0.10,0.28,frame.downfall);
    return envelope*spatial*cold*wet*celestial_clear_night();
}

// A distant gently folded oval curtain localized over the northern horizon;
// directional sphere evaluation, vertical aligned with world up, no screen overlay.
fn polar_curtain(d: vec3<f32>) -> vec3<f32> {
    let event=aurora_event();
    if event<=0.001 || d.y<0.055 || d.y>0.99 {return vec3<f32>(0.0);}
    let horizontal=normalize(vec2<f32>(d.x,d.z)+vec2<f32>(0.00001,0.00001));
    let north=vec2<f32>(0.0,-1.0);
    let az=atan2(horizontal.x,-horizontal.y);
    let sector=smoothstep(-0.18,0.58,dot(horizontal,north));
    if sector<=0.001 {return vec3<f32>(0.0);}
    let clock=frame.day_time*82.0+celestial_day_rand(0xb3782ff1u)*CELESTIAL_TAU;
    let fold_coord=vec3<f32>(az*0.64,0.33,0.24+clock*0.012);
    let fold=field(fold_coord);
    let detail=field(fold_coord*2.5+fold.brg*0.10);
    let rays=field(vec3<f32>(az*9.2+0.18*sin(clock*0.24),0.36+0.025*clock,0.74));
    let fade=smoothstep(0.055,0.20,d.y)*(1.0-smoothstep(0.82,0.99,d.y));
    let tone=mix(vec3<f32>(0.19,0.47,0.345),vec3<f32>(0.19,0.36,0.48),fold.g);
    let upper=vec3<f32>(0.31,0.245,0.43);
    let floor_h=0.33+0.10*sin(az*2.6)+0.20*(fold.r-0.5)+0.075*(detail.g-0.5);
    var sum=vec3<f32>(0.0);
    let count=select(select(1,2,summit_quality>=2u),3,summit_quality>=4u);
    for(var i=0;i<count;i++){
        let k=f32(i);
        let rim=floor_h+0.095*k+0.043*sin(az*9.8+fold.r*3.4+clock*0.43+k*1.63)
            +0.017*sin(az*27.0+clock*0.65+k*2.35);
        let delta=d.y-rim;
        let hem=exp(-abs(delta)*51.0);
        let curtain=smoothstep(-0.025,0.032,delta)*exp(-max(delta,0.0)*8.9);
        let filament=0.20+0.62*rays.g+0.20*detail.r;
        let plume=mix(tone,upper,smoothstep(0.05,0.22,delta));
        sum+=(tone*hem*0.18+plume*curtain*filament*0.60)*exp(-k*0.85);
    }
    return min(sum*event*sector*fade*clamp(aurora_power,0.0,2.0)*(0.52+0.40*detail.a),vec3<f32>(0.55));
}

fn lunar_disc(d: vec3<f32>, ml: f32) -> vec3<f32> {
    let body=normalize(frame.moon_direction);
    let phase=f32(u32(frame.moon_phase)%8u)*0.7853981633974483;
    let fraction=0.5+0.5*cos(phase);
    let moon_gain=clamp(moonlight,0.0,2.0);
    if moon_gain<=0.001 || ml<=0.0 {return vec3<f32>(0.0);}
    let halo=vec3<f32>(0.48,0.63,0.89)*(0.18*pow(ml,79.0)+0.068*pow(ml,8.0))*(0.10+0.9*fraction);
    var light=halo;
    // Apparent disk ~3.7 degrees; actual 8 phases produce crescent, quarter,
    // gibbous and new/full disk, with subtle earthshine rather than opaque glow.
    if ml>0.9985 {
        let axis=select(vec3<f32>(0.0,1.0,0.0),vec3<f32>(1.0,0.0,0.0),abs(body.y)>0.92);
        let u=normalize(cross(axis,body)); let v=cross(body,u);
        let uv=vec2<f32>(dot(d,u),dot(d,v))/0.032;
        let radius=length(uv);
        let aa=clamp(1.2/(0.032*max(256.0,frame.resolution.y)*max(0.55,frame.projection[1][1])),0.025,0.11);
        let disc=1.0-smoothstep(1.0-aa,1.0+aa,radius);
        let z=sqrt(max(0.0,1.0-dot(uv,uv)));
        let lit=smoothstep(-aa,aa,z*cos(phase)-uv.x*sin(phase));
        let rock=field(vec3<f32>(uv*0.41+vec2<f32>(0.22,0.41),z*0.25));
        let mare=smoothstep(0.49,0.75,rock.r*0.75+0.25*rock.a);
        let relief=(0.73+0.18*z+0.11*rock.g-0.27*mare)*(0.86+0.14*smoothstep(0.0,0.35,z));
        let bright=vec3<f32>(1.07,1.10,1.14)*relief;
        light+=mix(vec3<f32>(0.015,0.026,0.046),bright,lit)*disc;
    }
    return light*moon_gain;
}

