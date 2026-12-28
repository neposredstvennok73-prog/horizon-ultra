// Bloom, step 1, at a quarter of the world's size: what is bright enough to glow.
// Each texel here covers 4 x 4 of the picture's; four bilinear taps read all sixteen.
fn post(input: PostInput) -> vec4<f32> {
    if summit_quality==0u{return vec4<f32>(0.0);}
    let px = 1.0 / frame.resolution;
    var sum = vec3<f32>(0.0);
    var weight = 0.0;
    for (var i = 0; i < 4; i++) {
        let corner = vec2<f32>(f32(i & 1), f32(i >> 1u)) * 2.0 - 1.0;
        let uv = input.uv + corner * px;
        let c = display_color(textureSampleLevel(previous, linear_sampler, uv, 0.0).rgb);
        let l = luminance(c);
        // Only the brightest part glows; the open sky far less than lights and the sun. White
        // things (clouds, snow, quartz) glow less than coloured light sources of the same
        // brightness, so a snowfield at noon doesn't haze over.
        let sky = select(1.0, 0.15, depth_at(uv) == 0.0);
        let chroma = max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b));
        let white = mix(0.2, 1.0, smoothstep(0.05, 0.3, chroma));
        let peak=max(c.r,max(c.g,c.b));
        let emissive=smoothstep(1.02,1.44,peak)*smoothstep(0.26,0.68,chroma)
            *select(0.0,1.0,depth_at(uv)>0.0);
        let full=vec2<i32>(textureDimensions(scene_depth));
        let position=clamp(vec2<i32>(uv*vec2<f32>(full)),vec2<i32>(0),full-vec2<i32>(1));
        let surface=surface_at(position);
        let tagged=surface.present && surface.data< -0.25;
        let actual_source=select(0.0,smoothstep(0.46,0.97,peak),tagged);
        let hot=clamp(c,vec3<f32>(0.0),vec3<f32>(2.0))*
            (1.50*emissive+2.06*actual_source);
        // Bright sky aperture scatters light into a dark room. The gate
        // uses real sky pixels and the engine's smoothed camera sky light,
        // so there is no extra daytime wallpaper haze.
        let shelter=1.0-smoothstep(0.28,0.79,frame.eye_light_smooth.y);
        let opening=select(0.0,smoothstep(0.46,0.86,l)*shelter,depth_at(uv)==0.0 && frame.eye_in==0u);
        let bright = c * smoothstep(0.82,1.0,l)*sky*white+hot+c*opening*1.75;
        // Karis' average: a single very bright texel can't flicker the whole glow.
        let w = 1.0 / (1.0 + luminance(bright));
        sum += bright * w;
        weight += w;
    }
    return vec4<f32>(linear_color(sum / weight), 1.0);
}

