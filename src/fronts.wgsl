// Original deterministic world climate, extended for 0.2.
override precipitation_amount: f32 = 1.0;
override snow_softness: f32 = 0.8;
override rain_wetness: f32 = 1.0;
override puddle_amount: f32 = 1.0;
override puddle_reflections: bool = true;
override ripple_amount: f32 = 1.0;
override rain_detail: f32 = 0.85;
override cloud_amount: f32 = 1.0;
override fog_amount: f32 = 1.0;
override fog_ceiling: f32 = 76.0;
override sand_amount: f32 = 1.25;
override sand_streams: bool = true;
override wind_amount: f32 = 1.2;
override front_speed: f32 = 1.0;
override rain_variation: f32 = 0.8;
const front_demo: bool = false;
const freeze_weather: bool = false;
const storm_demo: u32 = 0u;
const disable_precipitation: bool = false;
const WEATHER_OMEGA: f32 = 0.00174532925199433;
fn weather_time() -> f32 {return select(frame.time,17.0,freeze_weather);}
fn outdoors_world() -> bool {
    return frame.dimension == 0 || (frame.dimension == 2 && frame.has_ceiling == 0u && frame.has_skylight != 0u);
}
fn clear_air() -> bool { return outdoors_world() && frame.eye_in == 0u && frame.blindness <= 0.001 && frame.darkness <= 0.001; }
fn weather_daylight() -> f32 { return smoothstep(-0.15,0.18,frame.sun_direction.y); }
fn dry_climate() -> f32 {
    // Exact known vanilla dry climate classes on this pinned build (camera biome fields).
    return select(0.0,1.0,frame.dimension==0 && frame.precipitation==0u && frame.temperature>=0.8 && frame.downfall<=0.05);
}
fn eye_exposure() -> f32 {return smoothstep(0.24,0.78,max(frame.eye_light_smooth.y,frame.eye_light.y));}
fn direction_angle() -> f32 {return 0.65 + weather_time()*WEATHER_OMEGA;}
fn wind_dir() -> vec2<f32> {let a=direction_angle();return vec2<f32>(cos(a),sin(a));}
fn weather_drift() -> vec2<f32> {
    // Closed hourly cycle because frame.time wraps exactly there.
    let a=direction_angle();return vec2<f32>(sin(a)-sin(0.65),cos(0.65)-cos(a))*1002.676*front_speed;
}
fn climate(xz: vec2<f32>) -> vec4<f32> {
    return textureSampleLevel(weather_cells,weather_cells_sampler,((xz-weather_drift())/70.0+0.5)/128.0,0.0);
}
fn storm_strength() -> f32 {
    let natural=clamp(frame.rain*0.7+frame.thunder*0.65,0.0,1.0);
    switch storm_demo {case 1u:{return 0.0;}case 2u:{return 0.70;}case 3u:{return 1.0;}default:{return natural;}}
}
fn moving_gust(xz: vec2<f32>,c: vec4<f32>) -> f32 {
    let phase=dot(xz-weather_drift(),wind_dir())*0.047;
    let front=0.5+0.5*sin(phase+c.g*3.0);
    let burst=smoothstep(0.46,0.98,front);
    return clamp(0.10+c.b*0.32+burst*(0.65+0.52*storm_strength()),0.0,1.5);
}
fn humidity(c: vec4<f32>) -> f32 {
    let shift=0.17*storm_strength()+select(0.0,0.16,front_demo);
    return smoothstep(0.39-shift,0.83-shift,c.r)*smoothstep(0.06,0.35,c.g);
}
fn sand_power(xz: vec2<f32>) -> f32 {
    let c=climate(xz); let g=moving_gust(xz,c);
    let storm=storm_strength();
    let gust=smoothstep(0.35,1.1,g);
    // Rare low clear gusts and a strong native storm-front response. Never changes game weather.
    let strength=0.09+gust*(0.45+storm*0.60)+storm*0.53+select(0.0,0.24,front_demo);
    return dry_climate()*sand_amount*strength;
}