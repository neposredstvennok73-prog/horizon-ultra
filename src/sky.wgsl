// Directional spectral sky + curved cloud shells. Horizon API 0.2 returns
// linear light; the common atmosphere functions use display-space hues so
// material/fog/reflection paths can share the same spectral balance.
fn sky(input: SkyInput) -> vec4<f32> {
    if !mountains() { return input.color; }
    let c=painted_sky_with_beams(normalize(input.direction),input.color.rgb);
    return vec4<f32>(linear_color(c),1.0);
}
