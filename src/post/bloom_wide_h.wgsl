// R17B wide horizontal: 25 normalized discrete taps represented by 13 bilinear samples.
override bloom_wide:f32=0.0;
override bloom:f32=0.065;
fn post(input:PostInput)->vec4<f32>{
    if summit_quality==0u || bloom_wide<=0.001 || bloom<=0.001 || frame.eye_in!=0u {return vec4<f32>(0.0);}
    let axis=vec2<f32>(1.0/f32(textureDimensions(bloom_wide_a).x),0.0);
    var sum=textureSampleLevel(bloom_wide_a,linear_sampler,input.uv,0.0)*0.075419965;
    sum+=(textureSampleLevel(bloom_wide_a,linear_sampler,input.uv+axis*1.487142753,0.0)+
        textureSampleLevel(bloom_wide_a,linear_sampler,input.uv-axis*1.487142753,0.0))*0.144558317;
    sum+=(textureSampleLevel(bloom_wide_a,linear_sampler,input.uv+axis*3.470029114,0.0)+
        textureSampleLevel(bloom_wide_a,linear_sampler,input.uv-axis*3.470029114,0.0))*0.121958918;
    sum+=(textureSampleLevel(bloom_wide_a,linear_sampler,input.uv+axis*5.452985662,0.0)+
        textureSampleLevel(bloom_wide_a,linear_sampler,input.uv-axis*5.452985662,0.0))*0.089808793;
    sum+=(textureSampleLevel(bloom_wide_a,linear_sampler,input.uv+axis*7.436051730,0.0)+
        textureSampleLevel(bloom_wide_a,linear_sampler,input.uv-axis*7.436051730,0.0))*0.057723983;
    sum+=(textureSampleLevel(bloom_wide_a,linear_sampler,input.uv+axis*9.419265636,0.0)+
        textureSampleLevel(bloom_wide_a,linear_sampler,input.uv-axis*9.419265636,0.0))*0.032383369;
    sum+=(textureSampleLevel(bloom_wide_a,linear_sampler,input.uv+axis*11.402664347,0.0)+
        textureSampleLevel(bloom_wide_a,linear_sampler,input.uv-axis*11.402664347,0.0))*0.015856637;
    return sum;
}
