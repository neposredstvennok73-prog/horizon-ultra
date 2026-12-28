// Firlight Astra — Polaris. Integrate a curved cloud shell against the mountain sky.
// Display-space colours below are converted once at the return to Horizon's linear target.
override sky_style: f32 = 1.0;
override natural_sky_light: f32 = 0.0;
override cloud_light_fill: f32 = 0.0;
const CURVE: f32 = ATMOS_CURVE;
fn shell_distance(height: f32, y: f32) -> f32 {
    let r = CURVE + frame.camera_position.y;
    let b = r*y;
    let s = CURVE + height;
    return max(0.0,sqrt(max(0.0,b*b + (s-r)*(s+r))) - b);
}
// Robust near-side intersection with a curved concentric cloud shell.
// Original shell distance was only the far intersection; when entering from
// above, that could lose the deck. Integrate the first visible shell span.
fn shell_interval(height: f32, y: f32) -> vec2<f32> {
    let r = CURVE + frame.camera_position.y;
    let s = CURVE + height;
    let b = r*y;
    let discriminant = b*b+(s-r)*(s+r);
    if discriminant<0.0 { return vec2<f32>(-1.0); }
    let root=sqrt(max(0.0,discriminant));
    return vec2<f32>(-b-root,-b+root);
}
fn cloud_segment(y: f32) -> vec2<f32> {
    let camera_y=frame.camera_position.y;
    // The geometric horizon depression is handled continuously in cloud_body.
    // Do not terminate the entire deck at an arbitrary screen horizon.
    let outer=shell_interval(cloud_altitude+BANK_HEIGHT,y);
    let inner=shell_interval(cloud_altitude,y);
    var start=max(0.0,outer.x);
    var end=outer.y;
    if inner.y>start && inner.x<=start {start=max(start,inner.y);}
    else if inner.x>start && inner.x<end {end=inner.x;}
    return vec2<f32>(start,max(start,min(end,start+3200.0)));
}
// Curved virtual ground hides only the far shell below its geometric tangent.
// A finite atmospheric limb softens that limit; cloud coverage is continuous
// through y=0, including from high viewpoints where the horizon dips.
fn sky_cloud_visibility(y:f32,start:f32)->f32 {
    if frame.camera_position.y>=cloud_altitude {return 1.0;}
    let radius=CURVE+max(frame.camera_position.y,49.0);
    let ground=CURVE+48.0;
    let tangent=-sqrt(max(0.0,1.0-(ground*ground)/(radius*radius)));
    let limb=smoothstep(tangent-0.035,tangent+0.07,y);
    let distant=mix(1.0,0.49,smoothstep(850.0,3600.0,start));
    return limb*distant;
}
fn cloud_h(t: f32, y: f32) -> f32 {
    let r = CURVE + frame.camera_position.y;
    return (sqrt(r*r + t*(t+2.0*y*r)) - CURVE - cloud_altitude) / BANK_HEIGHT;
}
fn sun_path(q: vec3<f32>, h: f32, light: vec3<f32>, rho: f32) -> f32 {
    if summit_quality < 2u || frame.sun_direction.y < -0.14 { return (1.0-h) * (0.65 + rho); }
    let cloud_xz=cloud_world(q,h);
    let up = max(0.07,light.y)/BANK_HEIGHT;
    var optical = 0.09 * rho;
    let taps=select(2,3,summit_quality>=3u && max(frame.rain,frame.thunder)<0.80);
    for (var j=0; j<taps; j++) {
        let u = (f32(j) + 0.6) / f32(taps);
        let s = 150.0*u*u;
        let probe_h = h + up*s;
        if probe_h >= 1.0 { break; }
        optical += cloud_density(weather_coord(cloud_xz + light.xz*s,probe_h),probe_h,false) * (u*10.0/f32(taps));
    }
    return optical;
}
// Optional moon cloud source. Reuse the actual world moon and discrete
// phase, and the same curved cloud field already visible to this ray.
// No added cloud geometry, opacity, star wash or post overlay.
override lunar_cloud_light:f32=0.0;
fn lunar_cloud_weight()->f32 {
    if lunar_cloud_light<=0.0 || frame.dimension!=0 || summit_quality<2u ||
       frame.eye_in!=0u || frame.in_water>0.001 || frame.in_lava>0.001 ||
       frame.blindness>0.001 || frame.darkness>0.001 || frame.night_vision>0.001 {
        return 0.0;
    }
    return clamp(lunar_cloud_light,0.0,1.0)*
        (1.0-smoothstep(-0.20,-0.095,frame.sun_direction.y));
}
fn lunar_cloud_source(d:vec3<f32>,distance:f32,regional:f32,powder:f32,
    density_factor:f32)->vec3<f32> {
    let moon=frame.moon_direction;
    let phase_gain=pow(clamp(lunar_phase_fraction(),0.0,1.0),0.72);
    let moon_gain=clamp(moonlight,0.0,2.0)*phase_gain;
    // A moon below the visible horizon, or new/disabled, cannot provide this
    // directional source. The existing diffuse night ambient remains intact.
    let elevation=smoothstep(0.006,0.13,moon.y);
    if moon_gain<=0.001 || elevation<=0.001 || dot(moon,moon)<0.99 ||
       dot(frame.light_direction,moon)<0.98 {return vec3<f32>(0.0);}
    let radial=d*distance+vec3<f32>(0.0,CURVE+frame.camera_position.y,0.0);
    let radius=length(radial);
    let ground=CURVE+48.0;
    let outer=CURVE+cloud_altitude+BANK_HEIGHT;
    if radius<=ground || radius>outer+0.04 {return vec3<f32>(0.0);}
    // Curved virtual ground horizon: a ray through the planet cannot directly
    // illuminate a cloud. Soft tangent at the same scaled radius as the
    // existing shell. This is a game-atmosphere geometry, not Earth-scale.
    let ground_ratio=ground/radius;
    let tangent=-sqrt(max(0.0,1.0-ground_ratio*ground_ratio));
    let local_mu=dot(radial,moon)/max(radius,0.001);
    let ground_visibility=smoothstep(tangent-0.008,tangent+0.025,local_mu);
    if ground_visibility<=0.001 {return vec3<f32>(0.0);}
    let advance=dot(radial,moon);
    let discriminant=advance*advance+outer*outer-radius*radius;
    if discriminant<0.0 {return vec3<f32>(0.0);}
    let exit_distance=max(0.0,sqrt(max(0.0,discriminant))-advance);
    // Bound an uncertain long grazing column rather than assuming a clear
    // half-space. Integrate actual same-shell density on two/three strata.
    let confidence=1.0-smoothstep(820.0,1400.0,exit_distance);
    if confidence<=0.001 {return vec3<f32>(0.0);}
    let travel=min(exit_distance,1100.0);
    let taps=select(2,3,summit_quality>=3u);
    var mass=0.0;
    for(var j=0;j<taps;j++){
        let ray_t=travel*(f32(j)+0.5)/f32(taps);
        let sample_radial=radial+moon*ray_t;
        let h=(length(sample_radial)-CURVE-cloud_altitude)/BANK_HEIGHT;
        if h>0.0 && h<1.0 {
            let wp=frame.camera_position.xz+sample_radial.xz;
            mass+=cloud_density(weather_coord(wp,h),h,false);
        }
    }
    let optical=mass*travel/f32(taps)*0.054*cloud_depth*cloud_amount*
        density_factor*(1.0+0.28*regional);
    let visibility=0.84*exp(-optical)+0.16*exp(-0.28*optical);
    let mu=max(0.0,dot(d,moon));
    let directional=0.44+0.28*min(2.6,atmosphere_mie_phase(mu,0.60))+0.20*pow(mu,22.0);
    // Pale cool-white local moon radiance within the existing display-model
    // source convention. No sun-like brightness, no fake moon-colored screen
    // veil; the same opaque cloud transmittance continues obscuring stars.
    let source=vec3<f32>(0.27,0.31,0.37)*sqrt(min(1.75,moon_gain))*elevation;
    return min(vec3<f32>(0.48),source*directional*ground_visibility*confidence*
        visibility*(0.64+0.36*clamp(powder,0.0,1.0)));
}

fn cloud_body(d: vec3<f32>, clear: vec3<f32>, col: vec3<f32>, sun: vec3<f32>,
              illumination: f32, twilight: f32) -> vec3<f32> {
    if cloud_cover<=0.001 || cloud_amount<=0.001 {return clear;}
    let segment=cloud_segment(d.y);
    let start=segment.x;
    let end=segment.y;
    if end-start<0.01 {return clear;}
    let fade=sky_cloud_visibility(d.y,start);
    if fade<=0.002 {return clear;}
    let dir = frame.light_direction;
    let mu = max(0.0,dot(dir,d));
    let silver = min(2.6,atmosphere_mie_phase(mu,0.65))*0.13*cloud_relief
        + (pow(mu,12.0)*0.16+pow(mu,72.0)*0.43)*cloud_relief;
    
    let fill = mix(vec3<f32>(0.045,0.082,0.145),atmosphere_sky_ambient()*0.52,illumination);
    let scatter = mix(vec3<f32>(0.13,0.19,0.31),sun,illumination);
    // Low sun lights the edge with filtered gold while the dense body takes
    // a restrained rose/slate colour from the surrounding twilight sky.
    let sky_twilight=mix(vec3<f32>(0.43,0.33,0.35),vec3<f32>(0.40,0.255,0.335),atmosphere_dusk());
    let indirect_sun=mix(sky_twilight,sun*0.46,0.32+0.25*mu);
    let bottom=mix(fill,indirect_sun,twilight*0.82);
    let density_factor = mix(0.59,1.0,illumination);
    let lunar_weight=lunar_cloud_weight();
    if summit_quality == 0u {
        // Four weather slices with a height-driven light model; no light marches.
        var pass_through = 1.0;
        var lit_cloud = vec3<f32>(0.0);
        for (var j = 0; j < 4; j++) {
            let t = mix(start,end,(f32(j)+0.48)*0.24);
            let h = cloud_h(t,d.y);
            let wp = frame.camera_position.xz + d.xz*t;
            let q=weather_coord(wp,h);
            let weather=cloud_sample(q,h,0.0);
            let rho=weather.x;
            let regional=weather.y;
            let a=1.0-exp(-rho*cloud_depth*cloud_amount*(end-start)*0.015*density_factor);
            let fair_puff=bottom*(0.75+0.42*h)+scatter*(0.08+0.31*h+0.25*silver);
            let storm_puff=bottom*(0.57+0.20*h)+scatter*(0.05+0.16*h+0.10*silver);
            let puff=mix(fair_puff,storm_puff,regional*0.81);
            lit_cloud += linear_color(puff)*(pass_through*a);
            pass_through *= 1.0-a;
        }
        return display_color(mix(linear_color(clear),linear_color(clear)*pass_through+lit_cloud,fade));
    }
    let count=select(select(select(9,17,summit_quality==2u),30,summit_quality>=3u),40,summit_quality>=4u);
    let stride = (end-start)/f32(count);
    // Fixed midpoint and footprint-filtered noise prevent coarse polygonal slices.
    let jitter=0.5;
    let detail=1.0-smoothstep(8.0,32.0,stride);
    var trans = 1.0;
    var radiance = vec3<f32>(0.0);
    for(var i=0; i<count; i++) {
        let t = start + (f32(i)+jitter)*stride;
        let h = cloud_h(t,d.y);
        let wp = frame.camera_position.xz + d.xz*t;
        let q = weather_coord(wp,h);
        let weather=cloud_sample(q,h,detail);
        let rho=weather.x;
        if rho > 0.002 {
            let regional=weather.y;
            let tau = sun_path(q,h,dir,rho)*cloud_depth*cloud_amount*density_factor*(1.0+regional*0.35);
            let powder = (1.0-exp(-5.0*rho));
            let shade = exp(-1.80*tau)*0.82 + 0.18*exp(-0.34*tau);
            var direct = scatter * (0.61 + silver) * shade * (0.64+0.36*powder);
            // Separate optional low-sun cloud lighting, only where the
            // existing sun_path density integration sees real incoming sun.
            // No new probes, no opacity changes, no clear-sky recolor.
            if natural_sky_light>0.0 && summit_quality>=2u {
                let sy=frame.sun_direction.y;
                let real_low_sun=smoothstep(0.008,0.055,sy)*(1.0-smoothstep(0.20,0.48,sy))*
                    select(0.0,1.0,dot(dir,frame.sun_direction)>0.98);
                let direct_path=smoothstep(0.27,0.82,shade);
                let forward=0.44+0.56*smoothstep(0.10,0.86,mu);
                let gate=clamp(natural_sky_light,0.0,1.0)*real_low_sun*direct_path*
                    forward*(1.0-smoothstep(0.42,0.88,regional));
                if gate>0.001 {
                    let warm=direct*vec3<f32>(1.14,1.0,0.69);
                    let normalized=warm*luminance(direct)/max(0.001,luminance(warm));
                    direct=mix(direct,normalized,gate)*(1.0+0.20*gate);
                }
            }
            // Replace only the previous direct night source with the actual moon
            // optical path. The existing ambient and alpha remain identical.
            if lunar_weight>0.001 {
                let lunar_direct=lunar_cloud_source(d,t,regional,powder,density_factor);
                direct=mix(direct,lunar_direct,lunar_weight);
            }
            var ambient = bottom*(0.66+0.55*h) + col*(0.048+0.085*h);
            // Bounded approximate multiple scattering: intercepted sunlight
            // diffuses into neighbouring droplets; existing optical path,
            // phase, density and transmittance are unchanged.
            if cloud_light_fill>0.0 && summit_quality>=2u {
                let daylight_gate=smoothstep(0.06,0.30,frame.sun_direction.y)*
                    select(0.0,1.0,dot(dir,frame.sun_direction)>0.98);
                let fair=(1.0-smoothstep(0.15,0.65,regional))*
                    (1.0-smoothstep(0.08,0.55,max(frame.rain,frame.thunder)));
                let trapped=(1.0-exp(-0.85*tau))*exp(-0.24*tau);
                let strength=clamp(cloud_light_fill,0.0,1.0)*daylight_gate*fair*
                    trapped*(0.75+0.25*clamp(h,0.0,1.0));
                // Existing directional shade remains unchanged; no additional
                // light march or flattening the dense dark core.
                ambient+=min(scatter*0.115,vec3<f32>(0.085))*strength;
            }
            // Local storm body loses sun transmission and silver lining; ambient
            // blue-grey fill survives so the volume retains depth at noon.
            let src = ambient*mix(1.0,0.68,regional)+direct*mix(1.0,0.54,regional);
            let alpha = 1.0-exp(-rho*cloud_depth*cloud_amount*stride*0.054*density_factor*(1.0+0.28*regional));
            radiance += linear_color(src) * (trans*alpha);
            trans *= 1.0-alpha;
            if trans<0.022 {break;}
        }
    }
    return display_color(mix(linear_color(clear),linear_color(clear)*trans+radiance,fade));
}
// Thin high ice cloud layer above the main curved deck. This is an
// extinction/scattering shell, composited behind lower cumulus/stratus,
// not a flat additive sky sticker. Wind shears the stretched ice streaks.
fn cirrus_layer(d:vec3<f32>,below:vec3<f32>,sun:vec3<f32>,day:f32,regional:f32)->vec3<f32> {
    if summit_quality<2u || d.y<=0.003 || day<=0.001 || cloud_cover<=0.001 ||
       cloud_amount<=0.001 || regional>=0.90 {return below;}
    let distance=shell_distance(cloud_altitude+BANK_HEIGHT+300.0,d.y);
    let world=frame.camera_position.xz+d.xz*distance-drift()*1.76;
    let heading=select(vec2<f32>(cos(0.65),sin(0.65)),wind_dir(),cloud_wind>0.001 && front_speed>0.001);
    let axes=vec2<f32>(dot(world,heading),dot(world,vec2<f32>(-heading.y,heading.x)));
    let x=axes/vec2<f32>(3100.0,940.0);
    let broad=field(vec3<f32>(x.x,0.292,x.y));
    let thin=field(vec3<f32>(x.x*2.0+broad.g*0.19,0.46,x.y*3.1+broad.b*0.08));
    let moisture=clamp(frame.downfall*0.63+atmosphere_variation()*0.24,0.0,1.0);
    let coverage=smoothstep(0.47,0.80,broad.r*0.56+thin.g*0.29+broad.b*0.15+moisture*0.055);
    let thickness=coverage*smoothstep(0.30,0.78,thin.b)*cloud_cover*min(1.0,cloud_amount)*
        (1.0-regional)*smoothstep(0.003,0.20,d.y);
    let optical=thickness*mix(0.53,0.20,d.y);
    let trans=exp(-optical);
    let mu=max(dot(d,frame.sun_direction),0.0);
    let tint=atmosphere_sky_ambient()*0.39+sun*(0.24+pow(mu,9.0)*0.17);
    return display_color(linear_color(below)*trans+linear_color(tint)*(1.0-trans));
}
// Clear-atmosphere crepuscular scattering from real moving cloud density.
// The viewing ray samples air below the first cloud-deck intersection.
// From each air point, trace parallel solar rays geometrically to a curved
// shell slice; transverse neighbors test whether that illuminated air
// actually borders a cloud shadow. No screen-space radial blur/streak map.
fn sky_beam_cloud_mass(p:vec3<f32>,sun:vec3<f32>,side:vec2<f32>,offset:f32,h:f32)->f32 {
    let radial=p+vec3<f32>(0.0,CURVE+frame.camera_position.y,0.0);
    let radius=CURVE+cloud_altitude+BANK_HEIGHT*h;
    let b=dot(radial,sun);
    let radial_sq=dot(radial,radial);
    let disc=b*b+radius*radius-radial_sq;
    if disc<=0.0 || radial_sq>=radius*radius {return 0.0;}
    let travel=sqrt(disc)-b;
    if travel<=0.0{return 0.0;}
    let wp=frame.camera_position.xz+p.xz+sun.xz*travel+side*offset;
    return cloud_density(weather_coord(wp,h),h,false);
}
fn sky_beam_visibility(mass:f32,sun_y:f32)->f32 {
    let slant=mix(1.7,0.90,smoothstep(0.12,0.58,sun_y));
    return exp(-mass*slant*3.8*cloud_depth*cloud_amount);
}
fn sky_crepuscular(d:vec3<f32>,sun_color:vec3<f32>,regional:f32)->vec3<f32> {
    let sun=frame.sun_direction;
    if summit_quality==0u || god_rays<=0.001 || cloud_cover<=0.001 || cloud_amount<=0.001 ||
       cloud_depth<=0.001 || sun.y<=0.005 || sun.y>=0.69 || d.y<=0.003 ||
       frame.camera_position.y>=cloud_altitude || regional>=0.96 {return vec3<f32>(0.0);}
    let low_sun=smoothstep(0.005,0.075,sun.y)*(1.0-smoothstep(0.37,0.69,sun.y));
    let mu=dot(d,sun);
    let forward=smoothstep(0.10,0.76,mu);
    let rain_visibility=1.0-smoothstep(0.37,0.83,max(frame.rain,frame.thunder));
    // The sky ray runs to the physical cloud shell, not a screen row. At the
    // geometric horizon the previous binary d.y cutoff switched potentially
    // nonzero in-scatter off in a single pixel. Smooth only the angular
    // optical contribution in the lowest ~3.5 degrees; preserve the real
    // density/shadow probes, cloud extinction, and every higher ray.
    let horizon_air=smoothstep(0.003,0.065,d.y);
    let sky_gate=low_sun*forward*(1.0-smoothstep(0.65,0.96,regional))*rain_visibility*horizon_air;
    if sky_gate<=0.002{return vec3<f32>(0.0);}
    let segment=cloud_segment(d.y);
    let end=min(segment.x,1450.0);
    if end<=40.0 {return vec3<f32>(0.0);}
    let side=normalize(vec2<f32>(-sun.z,sun.x)+vec2<f32>(0.00001,0.0));
    let samples=select(select(3u,4u,summit_quality>=2u),select(5u,6u,summit_quality>=4u),summit_quality>=3u);
    var scatter=0.0;
    var sum_weight=0.0;
    // Samples use fixed altitude/distance strata, no screen/time jitter.
    // Each slice has at most 3 coarse probes (4 Ultra+). Coarse density
    // uses the same 3D shell field/height/type as the full cloud march.
    for(var i=0u;i<6u;i+=1u) {
        if i>=samples {break;}
        let u=(f32(i)+0.5)/f32(samples);
        let t=mix(32.0,end,u);
        let p=d*t;
        let radial=p+vec3<f32>(0.0,CURVE+frame.camera_position.y,0.0);
        let altitude=max(0.0,length(radial)-CURVE-frame.camera_position.y);
        let weight=exp(-altitude/215.0)*(0.72+0.28*u);
        sum_weight+=weight;
        var mass=sky_beam_cloud_mass(p,sun,side,0.0,0.31);
        if summit_quality>=3u && sky_beam_visibility(mass,sun.y)>0.18 {
            mass=max(mass,0.78*sky_beam_cloud_mass(p,sun,side,0.0,0.56));
        }
        let lit=sky_beam_visibility(mass,sun.y);
        if lit<0.13 {continue;}
        // Neighboring parallel beams sample actual cloud shadows. The
        // world-distance aperture broadens slowly with path length.
        let spread=mix(65.0,125.0,smoothstep(60.0,1250.0,t));
        let left=sky_beam_visibility(sky_beam_cloud_mass(p,sun,side,-spread,0.31),sun.y);
        let right=sky_beam_visibility(sky_beam_cloud_mass(p,sun,side,spread,0.31),sun.y);
        let darker=min(left,right);
        let contrast=max(0.0,lit-darker);
        // A clear region with no adjacent blocker emits zero extra rays;
        // a fully blocked region also emits zero. Only real sunlit gaps
        // receive this positive in-scatter, strongest beside shadow edges.
        let gap=smoothstep(0.07,0.52,contrast)*smoothstep(0.18,0.83,lit)*smoothstep(0.12,0.65,1.0-darker);
        scatter+=gap*weight;
    }
    let average=scatter/max(sum_weight,0.001);
    // Reject weak scattered hints rather than laying a uniform glow over
    // the sky; retain broad genuinely illuminated columns.
    let normalized=pow(clamp((average-0.06)/0.94,0.0,1.0),1.16);
    let path=1.0-exp(-end/490.0);
    let strength=clamp(god_rays/0.55,0.0,2.2);
    let aerosol=clamp(atmosphere_aerosol(),0.55,1.45);
    // Return LINEAR incident radiance. The existing sky color converts once
    // around this addition; clouds will then occlude the far background.
    let energy=normalized*path*sky_gate*strength*aerosol*0.78;
    let tint=mix(linear_color(sun_color),vec3<f32>(1.0,0.92,0.80),0.27);
    return tint*min(0.55,energy);
}
fn painted_sky_impl(d:vec3<f32>,native_sky:vec3<f32>,beams:bool)->vec3<f32> {
    let sy=frame.sun_direction.y;
    let up=clamp(d.y,0.0,1.0);
    let day=smoothstep(-0.18,0.17,sy);
    let glow=smoothstep(-0.25,-0.01,sy)*(1.0-smoothstep(0.10,0.52,sy));
    let mu=max(dot(d,frame.sun_direction),0.0);
    let ml=max(dot(d,frame.moon_direction),0.0);
    let local_weather=cloud_front(frame.camera_position.xz+d.xz*180.0);
    let rainy=max(storm_strength()*0.67,local_weather);
    var base=atmosphere_radiance(d,rainy);
    if d.y<0.0 {
        // Match the actual directional clear-sky solution at the tangent.
        // The existing lower hemisphere palette takes over only below the
        // shallow angular transition, so atmosphere/cloud-front color cannot
        // jump at y=0. No screen-space filtering or cloud shape adjustment.
        base=mix(base,summit_band(d),smoothstep(0.0,0.055,-d.y));
    }
    base=mix(display_color(native_sky),base,clamp(sky_style,0.0,1.0));
    let sun=atmosphere_sun_color();
    let sunlit=smoothstep(-0.095,0.012,sy);
    // Analytical atmosphere already contains the aerosol aureole; add just
    // the finite solar disc and narrow forward glow, attenuated by weather.
        let aureole=sunlit*(1.0-rainy*0.80)*(0.10*pow(mu,130.0)+0.20*pow(mu,1150.0));
    base=display_color(linear_color(base)+linear_color(sun)*aureole);
    // Finite chromatic disc, not an unbounded additive white spike. Keep
    // warm color through the final shoulder/tonemap at low sun angles.
    let disk=smoothstep(0.99968,0.99980,mu)*sunlit*(1.0-rainy*0.91);
    base=mix(base,sun*1.18,disk);
    let night=(1.0-smoothstep(-0.24,0.014,sy))*smoothstep(0.0,0.14,up);
    if night>0.001 && rainy<0.995 {
        var dark=lunar_disc(d,ml);
        if starlight>0.0 {
            let glare=1.0-smoothstep(0.82,0.999,ml);
            dark+=(galactic_dust(d)+star_field(d))*clamp(starlight,0.0,2.0)*glare*smoothstep(0.02,0.31,up);
        }
        if meteors {dark+=meteor(d);}
        if aurora && aurora_power>0.0 {dark+=polar_curtain(d);}
        base+=dark*night*(1.0-rainy);
    }
    base=cirrus_layer(d,base,sun,day,rainy);
    var beam=vec3<f32>(0.0);
    if beams {
        beam=sky_crepuscular(d,sun,rainy);
        // A small background contribution approximates the more distant
        // part of the illuminated column. Actual lower clouds occlude it.
        base=display_color(linear_color(base)+beam*0.20);
    }
    let horizon=atmosphere_radiance(normalize(vec3<f32>(d.x,0.001,d.z)),rainy);
    let sky_rgb=cloud_body(d,base,horizon,sun,day,glow);
    // The sampled air is primarily IN FRONT OF the first cloud deck, so
    // composite its remaining bounded radiance after that deck. Only the
    // sky stage calls this path; local terrain/crown color is untouched.
    let foreground=beam*0.80;
    return display_color(max(linear_color(sky_rgb)+foreground,vec3<f32>(0.0)));
}

// Cheap legacy call for composite far fog; no second sky-beam integration.
fn painted_sky(d:vec3<f32>,native_sky:vec3<f32>)->vec3<f32> {
    return painted_sky_impl(d,native_sky,false);
}
fn painted_sky_with_beams(d:vec3<f32>,native_sky:vec3<f32>)->vec3<f32> {
    return painted_sky_impl(d,native_sky,true);
}
