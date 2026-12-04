// Fast Approximate Anti-Aliasing as a single full-screen post pass over a
// finished eye image. This is the well-tested three.js / NVIDIA FXAA 3.11
// quality variant: it reads the 4 diagonal + center neighbours, derives an
// edge direction from the luminance gradient, and blends across that edge.
@group(0) @binding(0) var source: texture_2d<f32>;
@group(0) @binding(1) var linear_sampler: sampler;

const LUMA: vec3<f32> = vec3<f32>(0.299, 0.587, 0.114);

@vertex
fn vs_fxaa(@builtin(vertex_index) i: u32) -> @builtin(position) vec4<f32> {
    let p = vec2<f32>(f32((i << 1u) & 2u), f32(i & 2u));
    return vec4<f32>(p * vec2<f32>(2.0, -2.0) + vec2<f32>(-1.0, 1.0), 0.0, 1.0);
}

@fragment
fn fs_fxaa(@builtin(position) p: vec4<f32>) -> @location(0) vec4<f32> {
    let size = vec2<f32>(f32(textureDimensions(source).x), f32(textureDimensions(source).y));
    let inv = vec2<f32>(1.0) / size;
    let uv = p.xy / size;

    let rgbNW = textureSampleLevel(source, linear_sampler, uv + vec2<f32>(-1.0, -1.0) * inv, 0.0).rgb;
    let rgbNE = textureSampleLevel(source, linear_sampler, uv + vec2<f32>( 1.0, -1.0) * inv, 0.0).rgb;
    let rgbSW = textureSampleLevel(source, linear_sampler, uv + vec2<f32>(-1.0,  1.0) * inv, 0.0).rgb;
    let rgbSE = textureSampleLevel(source, linear_sampler, uv + vec2<f32>( 1.0,  1.0) * inv, 0.0).rgb;
    let rgbM  = textureSampleLevel(source, linear_sampler, uv, 0.0);

    let lumaNW = dot(rgbNW, LUMA);
    let lumaNE = dot(rgbNE, LUMA);
    let lumaSW = dot(rgbSW, LUMA);
    let lumaSE = dot(rgbSE, LUMA);
    let lumaM  = dot(rgbM.rgb, LUMA);

    let lumaMin = min(min(lumaM, min(min(lumaNW, lumaNE), min(lumaSW, lumaSE))), 1.0);
    let lumaMax = max(max(lumaM, max(max(lumaNW, lumaNE), max(lumaSW, lumaSE))), 0.0);
    let lumaRange = max(lumaMax - lumaMin, 0.0078125); // 1/128

    // Edge direction, perpendicular to the luminance gradient.
    var dir = vec2<f32>(
        -((lumaNW - lumaNE) + (lumaSW - lumaSE)),
         ((lumaNW + lumaNE) - (lumaSW + lumaSE)),
    );
    // Flat area (no edge to smooth): keep the original colour.
    if dot(dir, dir) < 0.00000001 {
        return vec4<f32>(rgbM.rgb, rgbM.a);
    }
    let dirReduc = min(abs(dir), vec2<f32>(0.125)) * lumaRange; // 0.125 = 1/8
    dir = vec2<f32>(1.0) / (min(dirReduc, vec2<f32>(8.0)) * dir);

    let rgbA = (textureSampleLevel(source, linear_sampler, uv + dir * 0.5, 0.0).rgb
              + textureSampleLevel(source, linear_sampler, uv + dir, 0.0).rgb) * 0.5;
    let rgbB = rgbA * 0.5
              + (textureSampleLevel(source, linear_sampler, uv - dir * 0.5, 0.0).rgb
               + textureSampleLevel(source, linear_sampler, uv - dir, 0.0).rgb) * 0.25;

    let lumaB = dot(rgbB, LUMA);
    var rgb: vec3<f32>;
    if (lumaB < lumaMin || lumaB > lumaMax) {
        let rgbL2 = rgbA * 2.0 - rgbB;
        let lumaEnd = dot(rgbL2, LUMA);
        if lumaEnd < lumaMin {
            rgb = rgbA;
        } else if lumaEnd > lumaMax {
            rgb = rgbB;
        } else {
            rgb = rgbL2;
        }
    } else {
        rgb = rgbB;
    }
    return vec4<f32>(rgb, rgbM.a);
}
