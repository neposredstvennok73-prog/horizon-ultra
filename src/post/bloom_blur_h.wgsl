// R15 horizontal Gaussian, quarter-resolution. Linear-light, normalized,
// 9 discrete taps represented exactly by 5 bilinear samples.
// The horizontal and vertical passes form a connected positive footprint;
// no sparse outer-ring dots. Variance matches the older bloom halo budget.
fn post(input: PostInput) -> vec4<f32> {
    if summit_quality==0u {return vec4<f32>(0.0);}
    let texel=1.0/vec2<f32>(textureDimensions(bloom_a));
    let axis=vec2<f32>(texel.x,0.0);
    let center=textureSampleLevel(bloom_a,linear_sampler,input.uv,0.0).rgb*0.218662593;
    let near_pair=(textureSampleLevel(bloom_a,linear_sampler,input.uv+axis*1.392151813,0.0).rgb+
        textureSampleLevel(bloom_a,linear_sampler,input.uv-axis*1.392151813,0.0).rgb)*0.310836780;
    let far_pair=(textureSampleLevel(bloom_a,linear_sampler,input.uv+axis*3.264512650,0.0).rgb+
        textureSampleLevel(bloom_a,linear_sampler,input.uv-axis*3.264512650,0.0).rgb)*0.079831923;
    return vec4<f32>(center+near_pair+far_pair,1.0);
}
