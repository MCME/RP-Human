#version 330
#extension GL_ARB_separate_shader_objects : require

// 26.4's copy of the shader base's terrain.fsh (see terrain.vsh), made from
// 26.3's (mc26_3): the same, but for the boat's water mask (CHECK_WATER_MASK),
// new in 26.4. Translucent terrain is drawn three times when the game sorts
// transparency itself (OIT_*): twice for its alpha only, then for its colour.
// Water has to come out with the same alpha in all three, so it is worked out
// in full each time. With Improved Fog (IMPROVED_FOG) the land's edge fades
// into the sky behind it, as in 26.4's own (calculateFinalColor).
// Keep it in step with the 26.2 one in assets/ and 26.3's.

// this is 26.4 or newer (shader_base.overlay_defines), for the includes
#define MCME_MC_26_4

#include <minecraft:fog.glsl>
#include <minecraft:globals.glsl>
#include <minecraft:texture_sampling.glsl>
#include <minecraft:oit.glsl>
#include <minecraft:terrainglobals.glsl>

uniform sampler2D Sampler0;
#ifdef IMPROVED_FOG
uniform sampler2D SkySampler;
#ifdef CLOUDS_IN_FOG
uniform sampler2D CloudsSampler;
uniform sampler2D CloudsDepthSampler;
#endif
#endif
#ifdef CHECK_WATER_MASK
// where a boat is, the depth of its inside: the water doesn't show there
uniform sampler2D WaterMaskSampler;
#endif

layout(location = 0) in float sphericalVertexDistance;
layout(location = 1) in float cylindricalVertexDistance;
layout(location = 2) in vec4 vertexColor;
layout(location = 3) in float chunkVisibility;

layout(location = 4) in vec4 lightColor;
layout(location = 5) in vec2 texCoord;
layout(location = 6) in vec2 texCoord2;
layout(location = 7) in vec3 Pos;
layout(location = 8) in float transition;

layout(location = 9) flat in int isCustom;
layout(location = 10) flat in int noshadow;
layout(location = 11) flat in int maxLod;
layout(location = 12) flat in int blendTexture;
layout(location = 13) flat in vec4 texRect;
// the fluids (fluid.glsl)
layout(location = 14) in vec3 fluidWorld;
layout(location = 15) in vec4 waterLights;
layout(location = 16) in vec4 waterWeights;
layout(location = 17) in vec4 waterHeights;
layout(location = 18) in vec4 waterWarps;
layout(location = 19) in vec4 waterGusts;
layout(location = 20) in float waterWindSet;

#ifndef OIT_ALPHA_ONLY
layout(location = 0) out vec4 fragColor;
#endif

#include <minecraft:objmc_fragment.glsl>

// the fluids: the water for every pack, the modules the pack turned on
// (lava, ice), and a pack's own in its hooks
#include <minecraft:fluid.glsl>
#include <minecraft:water_config.glsl>
#include <minecraft:water.glsl>
#include <minecraft:mcme_modules.glsl>
#include <minecraft:mcme_lite.glsl>

// The pack's own terrain features (see terrain.vsh)
#define MCME_SECONDS (GameTime * 1200.0)
#define MCME_TEXCOORD texCoord
#define MCME_ATLAS_SIZE vec2(TextureSize)
#define MCME_FOG_START FogRenderDistanceStart
#define MCME_FOG_COLOR FogColor
#include <minecraft:mcme_hook_fragment_globals.glsl>

vec4 sampleColor(vec2 uv) {
    // Taken before branching: derivatives are undefined in divergent control flow.
    vec2 du = dFdx(uv);
    vec2 dv = dFdy(uv);
    if (isCustom == 1 && OBJMC_PASS)
        return sampleCustom(uv, du, dv, vec2(TextureSize));
    return UseRgss == 1 ? sampleRGSS(Sampler0, uv, 1.0f / TextureSize) : sampleNearest(Sampler0, uv, 1.0f / TextureSize);
}

#ifdef IMPROVED_FOG
// what is behind the terrain: the sky as it was drawn this frame, and the
// clouds where they are further off (vanilla's own)
vec3 sampleBackgroundColor(ivec2 pixelCoords) {
    vec3 skyColor = texelFetch(SkySampler, pixelCoords, 0).rgb;
    #ifdef CLOUDS_IN_FOG
    vec4 cloudColor = texelFetch(CloudsSampler, pixelCoords, 0);
    float cloudDepth = texelFetch(CloudsDepthSampler, pixelCoords, 0).r;
    float cloudsBehind = step(cloudDepth, gl_FragCoord.z);
    return mix(skyColor, cloudColor.rgb / (cloudColor.a > 0.0 ? cloudColor.a : 1.0), cloudColor.a * cloudsBehind);
    #else
    return skyColor;
    #endif
}
#endif

// The packs' own fog (fog.glsl), and - with Improved Fog - the last stretch of
// the render distance and the chunks still fading in, faded into the sky
// behind them as in 26.4's own terrain, so the land's edge meets the sky
// without a line. The render distance's fog is only that edge (a tenth of it,
// 4 to 64 blocks): the far terrain stays clear.
vec4 calculateFinalColor(vec4 color) {
    float fogValue = total_fog_value(sphericalVertexDistance, cylindricalVertexDistance, FogEnvironmentalStart, FogEnvironmentalEnd, FogRenderDistanceStart, FogRenderDistanceEnd) * FogColor.a;
    #ifdef IMPROVED_FOG
    float edgeValue = linear_fog_value(cylindricalVertexDistance, FogRenderDistanceStart, FogRenderDistanceEnd);
    float backgroundValue = max(smoothstep(0.9, 1.0, fogValue), edgeValue);
    if (backgroundValue > 0.0 || chunkVisibility < 1.0) {
        vec3 background = sampleBackgroundColor(ivec2(gl_FragCoord.xy));
        vec3 fogged = mix(color.rgb, mix(FogColor.rgb, background, backgroundValue), max(fogValue, edgeValue));
        color.rgb = mix(background, fogged, chunkVisibility);
    } else {
        color.rgb = mix(color.rgb, FogColor.rgb, fogValue);
    }
    #else
    color.rgb = mix(color.rgb, FogColor.rgb, fogValue);
    #endif
    #ifdef OIT_ACCUMULATE
    color = sampleColorForAccumulation(color);
    #endif
    return color;
}

void main() {
    // the second sample only for objmc's fading frames: transition is 0 on every other face, the same at all its vertices
    vec4 color = sampleColor(texCoord);
    if (transition > 0.0) color = mix(color, sampleColor(texCoord2), transition);
    // the cutout pass, with no fluid: a texel it drops goes before any other work (mcme_pass.glsl)
    if (MCME_CUTOUT_PASS && MCME_PASS_KINDS == 0u && isCustom == 0 && color.a < MCME_PASS_CUTOUT) discard;

    //custom lighting
    #define BLOCK
    #include <minecraft:objmc_light.glsl>

    // the fluids: which one this face is, if any, and where on it - taken
    // before branching, as it needs derivatives
    FluidFrame fluidHere = fluidFrame(fluidWorld, Pos, texCoord);
    WaterShore shore = waterShore(waterLights, waterWeights, waterHeights);
    waterWindGiven(waterWarps, waterGusts, waterWindSet);
#ifdef MCME_LITE
    int fluid = -1;     // the Lite zip: fluids as their textures
#else
    int fluid = isCustom == 0 && MCME_PASS_KINDS != 0u ? fluidKind(Sampler0, texCoord) : -1;
#endif
    // water: its colour and light as ever, its pattern and opacity its own,
    // in the passes its textures can be drawn in (mcme_pass.glsl)
    if ((fluid == WATER_STILL && MCME_PASS_HAS(WATER_STILL)) || (fluid == WATER_FLOWING && MCME_PASS_HAS(WATER_FLOWING))) {
        WaterLook water = waterLook(fluid, fluidHere, MCME_SECONDS, shore);
        vec3 lit = waterTint(vertexColor.rgb) * lightColor.rgb;
        color = vec4(mix(waterMurky(lit, water.murk) * water.shade, WATER_FOAM_COLOR * lightColor.rgb, water.foam), water.alpha);
    }

    #include <minecraft:mcme_modules_main.glsl>
    #include <minecraft:mcme_hook_fragment_main.glsl>
    #if !defined(OIT_ALPHA_ONLY) && !defined(IMPROVED_FOG)
    // A chunk that has just loaded fades in from the fog colour, as in vanilla
    // (with Improved Fog, from the sky behind it: calculateFinalColor).
    color = mix(FogColor * vec4(1, 1, 1, color.a), color, chunkVisibility);
    #endif

    objmcEdges(color, texCoord, vec2(TextureSize));

#ifdef ALPHA_CUTOUT
    if (color.a < ALPHA_CUTOUT) {
        discard;
    }
#endif

#ifdef CHECK_WATER_MASK
    if (gl_FragCoord.z <= texelFetch(WaterMaskSampler, ivec2(gl_FragCoord.xy), 0).r) {
        discard;
    }
#endif

    #ifdef OIT_ALPHA_ONLY
    executeAlphaOnlyPhase(gl_FragCoord.z, color.a);
    #else
    fragColor = calculateFinalColor(color);
    #endif
}
