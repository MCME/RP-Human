#version 330 core
#extension GL_ARB_separate_shader_objects : require

// 26.4's copy of the shader base's block_layer_opaque.fsh (see
// block_layer_opaque.vsh): 26.3's merged onto Sodium 0.9.4's own, with the
// boat's water mask (CHECK_WATER_MASK). The fog is 0.9.4's own, which with
// Improved Fog (IMPROVED_FOG) fades into the sky behind the land.
//
// From 26.3 translucent terrain is drawn three times
// when the game sorts transparency itself (OIT_*): twice for its alpha only,
// then for its colour, as in Sodium's own. Water has to come out with the same
// alpha in all three, so it is worked out in full each time - the light map,
// which carries the clock its pattern runs by, is bound in every pass. Keep it
// in step with the 26.2 one in assets/ and 26.3's.

// this is 26.4 or newer (shader_base.overlay_defines), for the includes
#define MCME_MC_26_4

#include <sodium:globals.glsl>
#include <sodium:fog.glsl>
#include <sodium:chunk_material.glsl>
#include <minecraft:oit.glsl>

layout(location = 1) in vec2 v_TexCoord; // The interpolated block texture coordinates
layout(location = 2) in vec2 v_FragDistance; // The fragment's distance from the camera (cylindrical and spherical)
layout(location = 3) in float v_fadeFactor;

#ifdef IMPROVED_FOG
uniform sampler2D SkySampler;
#endif

#ifdef CLOUDS_IN_FOG
uniform sampler2D CloudsSampler;
uniform sampler2D CloudsDepthSampler;
#endif

#ifdef CHECK_WATER_MASK
uniform sampler2D WaterMaskSampler;
#endif

const float ENVIRONMENTAL_BACKGROUND_BLEND_START = 0.9;

#ifdef IMPROVED_FOG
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

// objmc
layout(location = 4) in vec4 vertexColor;
layout(location = 5) in vec4 lightColor;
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

uniform sampler2D u_BlockTex; // The block texture
// the light map, for the time of day core/lightmap.fsh hides in it
// (mcme_clock.glsl): Sodium's own clock restarts with each region, which
// would part whatever moves at their edges
uniform sampler2D u_LightTex;

#ifndef OIT_ALPHA_ONLY
layout(location = 0) out vec4 fragColor; // The output fragment for the color framebuffer
#endif

vec4 sampleNearest(sampler2D source, vec2 uv, vec2 pixelSize, vec2 du, vec2 dv, vec2 texelScreenSize) {
    // Convert our UV back up to texel coordinates and find out how far over we are from the center of each pixel
    vec2 uvTexelCoords = uv / pixelSize;
    vec2 texelCenter = round(uvTexelCoords) - 0.5f;
    vec2 texelOffset = uvTexelCoords - texelCenter;

    // Move our offset closer to the texel center based on texel size on screen
    texelOffset = (texelOffset - 0.5f) * pixelSize / texelScreenSize + 0.5f;
    texelOffset = clamp(texelOffset, 0.0f, 1.0f);

    uv = (texelCenter + texelOffset) * pixelSize;
    return textureGrad(source, uv, du, dv);
}

vec4 sampleNearest(sampler2D source, vec2 uv, vec2 pixelSize) {
    vec2 du = dFdx(uv);
    vec2 dv = dFdy(uv);
    vec2 texelScreenSize = sqrt(du * du + dv * dv);
    return sampleNearest(source, uv, pixelSize, du, dv, texelScreenSize);
}

// Rotated Grid Super-Sampling
vec4 sampleRGSS(sampler2D source, vec2 uv, vec2 pixelSize) {
    vec2 du = dFdx(uv);
    vec2 dv = dFdy(uv);

    vec2 texelScreenSize = sqrt(du * du + dv * dv);
    float maxTexelSize = max(texelScreenSize.x, texelScreenSize.y);

    float minPixelSize = min(pixelSize.x, pixelSize.y);

    float transitionStart = minPixelSize * 1.0;
    float transitionEnd = minPixelSize * 2.0;
    float blendFactor = smoothstep(transitionStart, transitionEnd, maxTexelSize);

    float duLength = length(du);
    float dvLength = length(dv);
    float minDerivative = min(duLength, dvLength);
    float maxDerivative = max(duLength, dvLength);

    float effectiveDerivative = sqrt(minDerivative * maxDerivative);

    float mipLevelExact = max(0.0, log2(effectiveDerivative / minPixelSize));

    const vec2 offsets[4] = vec2[](
    vec2(0.125, 0.375),
    vec2(-0.125, -0.375),
    vec2(0.375, -0.125),
    vec2(-0.375, 0.125)
    );

    vec4 rgssColor = vec4(0.0);
    for (int i = 0; i < 4; ++i) {
        vec2 sampleUV = uv + offsets[i] * pixelSize;
        rgssColor += textureLod(source, sampleUV, mipLevelExact);
    }
    rgssColor *= 0.25;

    vec4 nearestColor = sampleNearest(source, uv, pixelSize, du, dv, texelScreenSize);

    return mix(nearestColor, rgssColor, blendFactor);
}

#define Sampler0 u_BlockTex
#include <minecraft:objmc_fragment.glsl>

// the fluids: the water for every pack, the modules the pack turned on
// (lava, ice), and a pack's own in its hooks
#include <minecraft:mcme_clock.glsl>
#include <minecraft:fluid.glsl>
#include <minecraft:water_config.glsl>
#include <minecraft:water.glsl>
#include <minecraft:mcme_modules.glsl>
#include <minecraft:mcme_lite.glsl>

// The pack's own terrain features (see block_layer_opaque.vsh)
#define MCME_SODIUM
#define MCME_SECONDS mcmeClockSeconds(u_LightTex)
#define MCME_REGION vec3(128.0, 64.0, 128.0)
#define MCME_TEXCOORD v_TexCoord
#define MCME_ATLAS_SIZE (1.0 / u_TexelSize)
#define MCME_FOG_START u_RenderFog.x
#define MCME_FOG_COLOR u_FogColor
#include <minecraft:mcme_hook_fragment_globals.glsl>

vec4 sampleColor(vec2 uv) {
    // Taken before branching: derivatives are undefined in divergent control flow.
    vec2 du = dFdx(uv);
    vec2 dv = dFdy(uv);
    if (isCustom == 1 && OBJMC_PASS)
        return sampleCustom(uv, du, dv, 1.0 / u_TexelSize);
    return u_UseRGSS ? sampleRGSS(u_BlockTex, uv, u_TexelSize) : sampleNearest(u_BlockTex, uv, u_TexelSize);
}

// Sodium 0.9.4's own: with Improved Fog the fog, the land's edge and the
// chunks still fading in fade into the sky behind them, as in 26.4's own.
// But without the haze over the land in the open (0 to 1024 blocks deep,
// heavier when flying over far land): only the fog that ends near, as in the
// packs' own fog.glsl - under water, in lava or snow, blinded, the Nether.
vec4 calculateFinalColor(vec4 color) {
    float near = 1.0 - smoothstep(96.0, 160.0, u_EnvironmentFog.y);
    float environmentalValue = linear_fog_value(v_FragDistance.y, u_EnvironmentFog.x, u_EnvironmentFog.y) * near;
    float renderDistanceValue = linear_fog_value(v_FragDistance.x, u_RenderFog.x, u_RenderFog.y);

    float environmentalBackgroundValue = smoothstep(ENVIRONMENTAL_BACKGROUND_BLEND_START, 1.0, environmentalValue);

    float fogValue = max(environmentalValue, renderDistanceValue);

    float backgroundFogValue = max(environmentalBackgroundValue, renderDistanceValue);

    if (backgroundFogValue > 0.0 || v_fadeFactor < 1.0) {
        #ifdef IMPROVED_FOG
        vec3 backgroundColor = sampleBackgroundColor(ivec2(gl_FragCoord.xy));
        vec3 targetColor = mix(u_FogColor.rgb, backgroundColor, backgroundFogValue);
        #else
        vec3 backgroundColor = u_FogColor.rgb;
        vec3 targetColor = backgroundColor;
        #endif
        vec3 foggedColor = mix(color.rgb, targetColor, fogValue);
        vec3 foggedFadedColor = mix(backgroundColor, foggedColor, v_fadeFactor);
        color = vec4(foggedFadedColor, color.a);
    } else {
        color.rgb = mix(color.rgb, u_FogColor.rgb, fogValue);
    }
    #ifdef OIT_ACCUMULATE
    color = sampleColorForAccumulation(color);
    #endif

    return color;
}

void main() {
    // the second sample only for objmc's fading frames: transition is 0 on every other face, the same at all its vertices
    vec4 color = sampleColor(v_TexCoord);
    if (transition > 0.0) color = mix(color, sampleColor(texCoord2), transition);
    // the cutout pass, with no fluid: a texel it drops goes before any other work (mcme_pass.glsl)
    if (MCME_CUTOUT_PASS && MCME_PASS_KINDS == 0u && isCustom == 0 && color.a < MCME_PASS_CUTOUT) discard;

    // Apply per-vertex color modulator - objmc's lighting for its models
#define BLOCK
#define SODIUM
#include <minecraft:objmc_light.glsl>

    // the fluids: which one this face is, if any, and where on it - taken
    // before branching, as it needs derivatives
    FluidFrame fluidHere = fluidFrame(fluidWorld, Pos, v_TexCoord);
    WaterShore shore = waterShore(waterLights, waterWeights, waterHeights);
    waterWindGiven(waterWarps, waterGusts, waterWindSet);
#ifdef MCME_LITE
    int fluid = -1;     // the Lite zip: fluids as their textures
#else
    int fluid = isCustom == 0 && MCME_PASS_KINDS != 0u ? fluidKind(u_BlockTex, v_TexCoord) : -1;
#endif
    // water: its colour and light as ever, its pattern and opacity its own,
    // in the passes its textures can be drawn in (mcme_pass.glsl);
    // foam along its shores, from smooth lighting
    if ((fluid == WATER_STILL && MCME_PASS_HAS(WATER_STILL)) || (fluid == WATER_FLOWING && MCME_PASS_HAS(WATER_FLOWING))) {
        WaterLook water = waterLook(fluid, fluidHere, MCME_SECONDS, shore);
        vec3 lit = waterTint(vertexColor.rgb) * lightColor.rgb;
        color = vec4(mix(waterMurky(lit, water.murk) * water.shade, WATER_FOAM_COLOR * lightColor.rgb, water.foam), water.alpha);
    }

#include <minecraft:mcme_modules_main.glsl>
#include <minecraft:mcme_hook_fragment_main.glsl>

    objmcEdges(color, v_TexCoord, 1.0 / u_TexelSize);

#ifdef ALPHA_CUTOUT
    if (color.a < ALPHA_CUTOUT) {
        discard;
    }
#endif

    #ifdef CHECK_WATER_MASK
    float waterMaskDepth = texelFetch(WaterMaskSampler, ivec2(gl_FragCoord.xy), 0).r;
    if (gl_FragCoord.z <= waterMaskDepth) {
        discard;
    }
    #endif

    #ifdef OIT_ALPHA_ONLY
    executeAlphaOnlyPhase(gl_FragCoord.z, color.a);
    #else
    fragColor = calculateFinalColor(color);
    #endif
}
