// Pinned 7ec3f5b kept-view resource. Meter actual visible scene,
// center-weighted, robust against one tiny source. One invocation/frame.
override eye_adaptation:f32=0.80;
fn compute(input:ComputeInput){
    if !input.in_bounds{return;}
    let dims=vec2<i32>(textureDimensions(scene_color));
    var logs=0.0;var linear_sum=0.0;var weights=0.0;
    for(var y=0;y<5;y++){
        for(var x=0;x<5;x++){
            let uv=(vec2<f32>(f32(x),f32(y))+vec2<f32>(0.5))/5.0;
            let point=clamp(vec2<i32>(uv*vec2<f32>(dims)),vec2<i32>(0),dims-vec2<i32>(1));
            let c=textureLoad(scene_color,point,0).rgb;
            let l=clamp(luminance(max(c,vec3<f32>(0.0))),0.001,2.0);
            let d=length(uv-vec2<f32>(0.5));
            let w=1.0+3.0*exp(-d*d*15.0);
            logs+=log(l)*w;linear_sum+=l*w;weights+=w;
        }
    }
    let geom=exp(logs/max(weights,0.001));
    let avg=linear_sum/max(weights,0.001);
    let meter=pow(mix(geom,avg,0.36),1.0/2.2);
    let local=frame.eye_light_smooth;
    let eye_lit=max(local.x,local.y*daylight());
    let cave=(1.0-smoothstep(0.40,0.90,eye_lit))*select(0.42,1.0,daylight()>0.2);
    let dark=1.0-smoothstep(0.080,0.38,meter);
    let target_gain=1.0+0.78*dark*cave*eye_adaptation;
    let old=textureLoad(eye_adapt_state_previous,vec2<i32>(0),0);
    // Closing the pupil is faster than opening; history resets on load/pause,
    // resize, teleport/world changes. No frame-rate-dependent increments.
    let half_life=select(1.85,0.52,target_gain<old.x);
    let weight=1.0-exp(-0.69314718*clamp(frame.delta_time,0.0,0.20)/half_life);
    let adapt_enabled=frame.eye_in==0u && mountains() && frame.blindness<0.001 && frame.darkness<0.001 && eye_adaptation>0.001;
    let gain=select(target_gain,mix(clamp(old.x,1.0,1.78),target_gain,weight),old.a>0.5 && frame.reset_reasons==0u && frame.delta_time>0.0 && dot(frame.camera_motion,frame.camera_motion)<36.0);
    textureStore(eye_adapt_state,vec2<i32>(0),vec4<f32>(select(1.0,gain,adapt_enabled),meter,target_gain,1.0));
}
