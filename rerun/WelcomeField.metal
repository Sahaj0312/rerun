#include <metal_stdlib>
using namespace metal;

// Bend the wavefronts with two opposing oscillations.
[[ stitchable ]] half4 welcomeField(float2 position, half4 color, float4 bounds, float phase, float textInset) {
    float2 uv = position / bounds.zw;
    float2 p = (position - bounds.zw * .5) / min(bounds.z, bounds.w);
    float x = p.x, y = p.y;
    float sway = sin(3.4 * x - 1.9 * y + phase);
    float roll = cos(2.1 * x + 4.6 * y - phase);
    float z = y * 7.4 + 3.7 * x + 1.6 * sway + 1.12 * roll;
    float wave = z - phase + .35 * sin(2. * z + phase);
    float crest = .5 + .5 * cos(wave);
    float light = crest * crest * crest;
    float glint = powr(crest, 36.);
    float echo = powr(.5 + .5 * cos(wave * 7. + roll * 2.), 7.);

    // Leave the grid anchored. Only the diameter and tone of the dots change.
    float2 grid = position / 3.6;
    float radius = .08 + .23 * light + .065 * echo;
    float aa = .55 * fwidth(grid.x);
    float dots = 1. - smoothstep(radius - aa, radius + aa, length(grid - round(grid)));

    // Keep motion across the entire canvas but reserve peak brightness for open space.
    float center = max(.125, textInset / bounds.w);
    float space = smoothstep(center, center + .11, abs(uv.y - .495));
    space *= smoothstep(.115, .205, min(uv.y, 1. - uv.y));
    float gain = .105 + .895 * space;
    half3 ink = mix(half3(.005, .14, .605), color.rgb, half(.13 + .77 * crest));
    half3 sheen = half3(.20, .78, 1.);
    ink = mix(ink, sheen, half(gain * (.30 * light + .35 * glint + .21 * echo)));
    ink = mix(ink, half3(.75, .95, 1.), half(gain * dots * (.15 + .42 * light + .22 * echo)));
    return half4(ink, 1.);
}
