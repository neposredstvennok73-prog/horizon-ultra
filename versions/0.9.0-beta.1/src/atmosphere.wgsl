// Firlight Astra / Polaris. World-space weather field shared by sky and surfaces.
// R: smooth weather, G: lobes, B: turbulent detail, A: cellular erosion.
// The lookup is periodic on all three axes, trilinear, in data space.
override summit_quality: u32 = 3u;
// Same existing control used by near-volume and far-sky shafts.
override god_rays: f32 = 0.55;
override cloud_cover: f32 = 0.60;
override cloud_depth: f32 = 1.0;
override cloud_wind: f32 = 1.0;
override cloud_shade: f32 = 0.80;
override cloud_altitude: f32 = 342.0;
override cloud_relief: f32 = 1.0;
const BANK_HEIGHT: f32 = 126.0;
fn mountains() -> bool {
    return frame.dimension == 0 || (frame.dimension == 2 && frame.has_ceiling == 0u && frame.has_skylight != 0u);
}
fn field(p: vec3<f32>) -> vec4<f32> {
    return textureSampleLevel(billows, billows_sampler, p, 0.0);
}
fn drift() -> vec2<f32> {
    // Same continuous weather clock and front direction as real rain/foliage.
    // Preserve a separate cloud speed control; no wrap seam at one hour.
    return weather_drift() * (1.55 * cloud_wind);
}
fn weather_coord(xz: vec2<f32>, h: f32) -> vec3<f32> {
    let x = (xz - drift()) / 980.0;
    return vec3<f32>(x.x + 0.312 - h * 0.025, h * 0.165 + 0.42, x.y + 0.715 + h * 0.01);
}
// Invert the q projection to sample the same geographical weather cells
// at the actual cloud location, including solar probes and cloud shadows.
fn cloud_world(q: vec3<f32>, h: f32) -> vec2<f32> {
    return (vec2<f32>(q.x - 0.312 + h*0.025,q.z - 0.715 - h*0.01))*980.0 + drift();
}
fn cloud_front(xz: vec2<f32>) -> f32 {
    let c = climate(xz);
    let wet_cell = smoothstep(0.19,0.78,c.r)*mix(0.55,1.0,c.g);
    // Fair-weather clouds remain sparse: native rain/thunder can fill the
    // humid front without homogenising the whole sky into a grey screen.
    return clamp(storm_strength()*(0.36+0.64*wet_cell) + select(0.0,0.10*wet_cell,front_demo),0.0,1.0);
}
// The weather field selects between broken fair cumulus, humid sheet
// stratus and deeper storm convection. Density is still integrated in the
// curved three-dimensional shell; cloud type is not a painted overlay.
fn cloud_shape_with_region(q:vec3<f32>,h:f32)->vec2<f32> {
    let a = field(q);
    let b = field(q * 2.05 + vec3<f32>(0.0,0.31,0.0));
    let c = climate(cloud_world(q,h));
    let wet_cell = smoothstep(0.19,0.78,c.r)*mix(0.55,1.0,c.g);
    let regional = clamp(storm_strength()*(0.36+0.64*wet_cell),0.0,1.0);
    let moisture = mix(clamp(frame.downfall,0.0,1.0),wet_cell,0.63);
    let sheet = smoothstep(0.46,0.89,moisture + regional*0.18)
        * (1.0-0.56*smoothstep(0.53,0.95,regional));
    let cover = (cloud_cover-0.5)*0.78 + regional*0.31;
    let cumulus_mass = a.r*0.48+a.g*0.19+a.b*0.09+b.g*0.24;
    let tower_top = mix(0.43,0.98,smoothstep(0.29,0.76,cumulus_mass+cover*0.46+regional*0.18));
    // A relatively flat condensed base, lobed top and rounded shoulder.
    let tower = smoothstep(0.015,0.13,h)*(1.0-smoothstep(tower_top*0.59,tower_top,h));
    let stratus_mass = 0.65*a.r+0.22*b.r+0.13*b.b;
    let sheet_top = mix(0.36,0.62,moisture);
    let layer = smoothstep(0.025,0.105,h)*(1.0-smoothstep(sheet_top*0.70,sheet_top,h));
    let cumulus = (cumulus_mass-0.51+cover+(tower-1.0)*0.53)*4.6;
    let stratus = (stratus_mass-0.51+cover+moisture*0.055+(layer-1.0)*0.62)*4.1;
    return vec2<f32>(mix(cumulus,stratus,sheet),regional);
}
fn cloud_base_shape(q:vec3<f32>,h:f32)->f32 {
    return cloud_shape_with_region(q,h).x;
}
// Reuse the geographic climate sample for the cloud's local lighting.
// A tuple-like vector is compatible with all existing scalar call sites.
fn cloud_sample(q:vec3<f32>,h:f32,detail:f32)->vec2<f32> {
    if h<=0.0 || h>=1.0 {return vec2<f32>(0.0);}
    let shape=cloud_shape_with_region(q,h);
    let core=shape.x;
    if core < -0.32 {return vec2<f32>(0.0,shape.y);}
    var d = core;
    if detail > 0.001 && summit_quality >= 2u {
        let f = field(q * 4.4 + vec3<f32>(h * 0.07, 0.0, 0.0));
        d += ((f.g - 0.53) * 0.67 + (f.b - 0.5) * 0.32)*detail;
        if summit_quality >= 3u {
            let fine = field(q * 11.0 + f.brg * 0.082);
            d += (fine.a - 0.50) * 0.30*detail*detail;
        }
    }
    let rho=smoothstep(0.0,1.0,clamp(d,0.0,1.0))*smoothstep(0.0,0.10,h);
    return vec2<f32>(rho,shape.y);
}
fn cloud_density_filtered(q:vec3<f32>,h:f32,detail:f32)->f32 {
    return cloud_sample(q,h,detail).x;
}
fn cloud_density(q:vec3<f32>,h:f32,detailed:bool)->f32 {
    return cloud_density_filtered(q,h,select(0.0,1.0,detailed));
}
// Curved optical path to the deck (same radius/height convention as
// the sky's cloud shell). A two-point bounded estimate projects real mass,
// rather than an unrelated planar noise shadow onto terrain.
const ATMOS_CURVE: f32 = 5800.0;
fn atmosphere_shell_distance(observer_height: f32,height: f32,y: f32)->f32 {
    let r=ATMOS_CURVE+observer_height;
    let b=r*y;
    let s=ATMOS_CURVE+height;
    return max(0.0,sqrt(max(0.0,b*b+(s-r)*(s+r)))-b);
}
fn cloud_transmission(p: vec3<f32>) -> f32 {
    if summit_quality==0u || cloud_shade<=0.0 || cloud_cover<=0.0 || cloud_amount<=0.001 || frame.sun_direction.y<0.015 {
        return 1.0;
    }
    let sun=frame.sun_direction;
    let wp=frame.camera_position+p;
    // Above the deck no cloud can stand between this point and an upward sun.
    if wp.y>=cloud_altitude+BANK_HEIGHT {return 1.0;}
    // Remap the two quadrature strata onto the remaining shell column when
    // inside it. Both stay above the observer; below cloud base the original
    // .28/.56 heights are unchanged. Weight by remaining optical depth, so
    // climbing out of the cloud continuously restores full transmission.
    let lower=clamp((wp.y-cloud_altitude)/BANK_HEIGHT,0.0,1.0);
    let remaining=1.0-lower;
    let h1=lower+0.28*remaining;
    let t1=atmosphere_shell_distance(wp.y,cloud_altitude+BANK_HEIGHT*h1,sun.y);
    let q=weather_coord(wp.xz+sun.xz*t1,h1);
    var mass=cloud_density(q,h1,false);
    if summit_quality>=2u {
        let h2=lower+0.56*remaining;
        let t2=atmosphere_shell_distance(wp.y,cloud_altitude+BANK_HEIGHT*h2,sun.y);
        mass=0.63*mass+0.37*cloud_density(weather_coord(wp.xz+sun.xz*t2,h2),h2,false);
    }
    mass*=remaining;
    let weight=smoothstep(0.015,0.22,sun.y)*cloud_shade;
    let air_path=mix(1.42,0.84,smoothstep(0.16,0.9,sun.y));
    return 1.0-weight*0.86*(1.0-exp(-2.6*mass*air_path*cloud_depth*cloud_amount));
}

// Bounded physically motivated spectral sky. The Rayleigh terms follow
// wavelength^-4 and the aerosol term is nearly achromatic. Optical mass
// is capped at the horizon to represent a curved finite atmosphere.
// Outputs are display-referred for the existing Daybreak material path;
// sky() decodes once to the shader API's linear-light target.
const ATMOS_RAYLEIGH: vec3<f32> = vec3<f32>(0.066,0.145,0.330);
const ATMOS_MIE: vec3<f32> = vec3<f32>(0.091,0.082,0.070);
fn atmosphere_day_hash(day:u32)->f32 {
    var f=fract(f32(day%4096u)*0.17331+0.3729);
    f=fract(f*(f+31.73));
    return fract(f*23.71);
}
fn atmosphere_variation()->f32 {
    // Smooth day-to-day interpolation, including the midnight boundary.
    let d=frame.day_count%4096u;
    let t=smoothstep(0.0,1.0,clamp(frame.day_time,0.0,1.0));
    return mix(atmosphere_day_hash(d),atmosphere_day_hash((d+1u)%4096u),t);
}
fn atmosphere_dusk()->f32 {
    // day_time 0 sunrise, .25 noon, .5 sunset. Smooth, not a palette switch.
    return 0.5-0.5*cos(6.2831853*frame.day_time);
}
fn atmosphere_airmass(elevation:f32)->f32 {
    let y=max(0.0,elevation);
    return min(8.5,inverseSqrt(y*y+0.0144));
}
fn atmosphere_aerosol()->f32 {
    let warm=smoothstep(0.35,1.25,frame.temperature);
    let humid=clamp(frame.downfall,0.0,1.0);
    let arid=(1.0-humid)*warm;
    let rain=max(frame.rain,frame.thunder);
    return clamp(0.54+humid*0.34+arid*0.30+atmosphere_variation()*0.29+rain*0.40,0.45,1.7);
}
fn atmosphere_sun_color()->vec3<f32> {
    let aerosol=atmosphere_aerosol();
    let sun_mass=atmosphere_airmass(frame.sun_direction.y);
    let low_sun=1.0-smoothstep(0.08,0.55,frame.sun_direction.y);
    let extinction=ATMOS_RAYLEIGH*(0.72+0.84*low_sun)+ATMOS_MIE*aerosol*0.42;
    let filtered=exp(-extinction*sun_mass);
    // Normalize chromaticity, rather than darkening sunlight a second time.
    let color=display_color(filtered/max(filtered.r,0.001));
    let dusk=atmosphere_dusk();
    let daily=atmosphere_variation();
    let humid=clamp(frame.downfall,0.0,1.0);
    let moist=smoothstep(0.36,0.87,humid*0.54+daily*0.58);
    let dust=smoothstep(0.30,0.85,(1.0-humid)*0.57+(1.0-daily)*0.43)*
        smoothstep(0.25,1.2,frame.temperature);
    let warm=mix(vec3<f32>(1.0,0.97,1.005),vec3<f32>(1.0,0.92,0.90),dusk);
    let tint=mix(warm,vec3<f32>(1.0,0.96,1.035),moist*0.62)*
        mix(vec3<f32>(1.0),vec3<f32>(1.0,0.92,0.83),dust*0.50);
    let horizon=1.0-smoothstep(0.045,0.42,frame.sun_direction.y);
    return clamp(color*mix(vec3<f32>(1.0),tint,horizon*(0.42+0.32*daily)),vec3<f32>(0.0),vec3<f32>(1.05));
}
fn atmosphere_sky_ambient()->vec3<f32> {
    let day=smoothstep(-0.18,0.18,frame.sun_direction.y);
    let humid=clamp(frame.downfall*0.55+frame.rain*0.40,0.0,1.0);
    let clear=mix(vec3<f32>(0.53,0.68,0.93),vec3<f32>(0.79,0.89,1.0),day);
    return mix(clear,vec3<f32>(0.89,0.93,0.98),humid*0.34);
}
fn atmosphere_rayleigh_phase(mu:f32)->f32 {return 0.75*(1.0+mu*mu);}
fn atmosphere_mie_phase(mu:f32,g:f32)->f32 {
    let den=max(0.075,1.0+g*g-2.0*g*mu);
    return (1.0-g*g)/(den*sqrt(den));
}
fn atmosphere_radiance(ray:vec3<f32>,regional:f32)->vec3<f32> {
    let sy=frame.sun_direction.y;
    let up=clamp(ray.y,0.0,1.0);
    let mu=clamp(dot(ray,frame.sun_direction),-1.0,1.0);
    let solar=atmosphere_sun_color();
    let aerosol=atmosphere_aerosol()*(1.0+0.28*regional);
    let beta_m=ATMOS_MIE*aerosol;
    let beta=ATMOS_RAYLEIGH+beta_m;
    let mass=atmosphere_airmass(up);
    let scattered=vec3<f32>(1.0)-exp(-beta*mass);
    let day=smoothstep(-0.19,0.14,sy);
    let twilight=smoothstep(-0.25,-0.01,sy)*(1.0-smoothstep(0.10,0.52,sy));
    let phase_r=atmosphere_rayleigh_phase(mu);
    let phase_m=min(3.2,atmosphere_mie_phase(mu,0.62));
    let forward=pow(max(mu,0.0),2.1);
    // At twilight, the higher atmosphere remains lit after the direct
    // horizon sun fades. Rayleigh still supplies the cool zenith.
    let spectral=linear_color(solar);
    let diffuse_r=(ATMOS_RAYLEIGH/beta)*scattered*phase_r*mix(vec3<f32>(0.68,0.80,1.0),spectral,0.32);
    let diffuse_m=(beta_m/beta)*scattered*phase_m*spectral*0.34;
    let night=linear_color(mix(vec3<f32>(0.028,0.046,0.098),vec3<f32>(0.075,0.115,0.190),1.0-smoothstep(0.0,0.68,up)));
    var radiance=night+(diffuse_r*1.47+diffuse_m)*(day*0.92+twilight*0.10);
    var color=display_color(max(radiance,vec3<f32>(0.0)));
    // A restrained warm forward-scattering belt and cool opposite-sun
    // twilight (Earth shadow / ozone path). The day seed and dusk fraction
    // vary the spectral balance continuously, never change hue per frame.
    let dusk=atmosphere_dusk();
    let variation=atmosphere_variation();
    let humid=clamp(frame.downfall,0.0,1.0);
    // Plausible continuous aerosol regimes: moist pink/violet multiple
    // scattering, clear apricot, warm dusty amber. No categorical day switch.
    let moist=smoothstep(0.32,0.86,humid*0.53+variation*0.63+regional*0.09);
    let dust=smoothstep(0.33,0.88,(1.0-humid)*0.58+(1.0-variation)*0.48)*
        smoothstep(0.15,1.15,frame.temperature)*(1.0-moist*0.65);
    let clear_peach=mix(vec3<f32>(0.99,0.68,0.40),vec3<f32>(1.06,0.55,0.30),dusk);
    let humid_peach=mix(vec3<f32>(0.98,0.51,0.58),vec3<f32>(1.00,0.41,0.53),dusk);
    let dusty_peach=mix(vec3<f32>(1.05,0.62,0.30),vec3<f32>(1.10,0.47,0.22),dusk);
    let peach=mix(mix(clear_peach,humid_peach,moist),dusty_peach,dust);
    let rose_clear=mix(vec3<f32>(0.54,0.49,0.63),vec3<f32>(0.67,0.43,0.49),dusk);
    let rose_humid=mix(vec3<f32>(0.55,0.44,0.66),vec3<f32>(0.65,0.38,0.59),dusk);
    let rose=mix(rose_clear,rose_humid,moist);
    let belt=mix(rose,peach,forward*mix(0.91,0.70,moist));
    let band_height=mix(2.75,1.85,moist)+dust*0.30;
    let belt_weight=twilight*exp(-up*band_height)*mix(0.49,0.97,forward);
    color=mix(color,belt,belt_weight*(1.0-0.38*regional));
    // Longer cool blue hour on humid days, kept low-energy and high in sky.
    let bluehour=smoothstep(-0.24,-0.12,sy)*(1.0-smoothstep(-0.10,-0.015,sy));
    let blue_tint=mix(vec3<f32>(0.070,0.108,0.188),vec3<f32>(0.094,0.125,0.205),moist);
    color=mix(color,blue_tint,bluehour*smoothstep(0.04,0.72,up)*moist*0.26);
    let overcast=mix(vec3<f32>(0.075,0.105,0.158),vec3<f32>(0.44,0.50,0.57),day);
    return mix(color,overcast,clamp(regional*(0.35+0.18*(1.0-up)),0.0,0.68));
}
// Cheap analytic clear-sky reflection fallback (no disc/cloud march or
// celestial layer). Actual SSR/RT remains the first choice for geometry.
fn atmosphere_clear_radiance(d:vec3<f32>)->vec3<f32> {
    let regional=clamp(storm_strength()*(0.47+0.36*frame.downfall),0.0,1.0);
    return atmosphere_radiance(d,regional);
}
// Shared far fog stays directionally tied to clear sky, but downward rays
// retain cooler ridge colors. It does not inject near-forest fog.
fn summit_band(ray: vec3<f32>) -> vec3<f32> {
    let day=smoothstep(-0.18,0.17,frame.sun_direction.y);
    let regional=cloud_front(frame.camera_position.xz+ray.xz*120.0);
    let projected=normalize(vec3<f32>(ray.x, max(0.0,ray.y),ray.z)+vec3<f32>(0.0,0.0001,0.0));
    let horizon=atmosphere_radiance(projected,regional);
    let low=smoothstep(0.0,0.48,-ray.y);
    let cold=mix(vec3<f32>(0.064,0.111,0.183),vec3<f32>(0.32,0.47,0.58),day);
    return mix(horizon,cold,low*0.75);
}
