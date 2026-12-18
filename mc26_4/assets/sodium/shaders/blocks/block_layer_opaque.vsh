#version 330
#extension GL_ARB_separate_shader_objects : require

// 26.4's copy of the shader base's block_layer_opaque.vsh (the pack's overlay
// mc26_4, see pack.mcmeta), on Sodium 0.9.4 for 26.4: 26.3's (mc26_3) merged
// onto Sodium 0.9.4's own, which always has fog, calls the fade factor
// v_fadeFactor and draws relative to the camera's place within its block
// (u_CameraOffset). Keep it in step with the 26.2 one in assets/ and 26.3's.

// this is 26.4 or newer (shader_base.overlay_defines), for the includes
#define MCME_MC_26_4

#include <sodium:globals.glsl>
#include <sodium:fog.glsl>
#include <sodium:chunk_vertex.glsl>

layout(location = 1) out vec2 v_TexCoord;
layout(location = 2) out vec2 v_FragDistance;
layout(location = 3) out float v_fadeFactor;

uniform isamplerBuffer u_SectionTimeInfo;

#ifdef VULKAN
layout(push_constant) uniform PC {
    vec3 u_RegionOffset;
    int u_CurrentTime;
    uint u_RegionID;
};
#else
uniform vec3 u_RegionOffset;
uniform int u_CurrentTime;
uniform uint u_RegionID;
#endif

// The light map texture sampler. Sodium binds it in every pass, so it's kept
// in the alpha-only ones too, where Sodium's own shader leaves it out.
uniform sampler2D u_LightTex;

// objmc: the block atlas, which holds each model's geometry. Sodium's v_Color
// is split into its colour and light, as objmc lights its models itself.
uniform sampler2D u_BlockTex;
layout(location = 4) out vec4 vertexColor;
layout(location = 5) out vec4 lightColor;
layout(location = 6) out vec2 texCoord2;
layout(location = 7) out vec3 Pos;
layout(location = 8) out float transition;
layout(location = 9) flat out int isCustom;
layout(location = 10) flat out int noshadow;
layout(location = 11) flat out int maxLod;
layout(location = 12) flat out int blendTexture;
layout(location = 13) flat out vec4 texRect;
// the fluids (fluid.glsl): the position, mod 64 blocks
layout(location = 14) out vec3 fluidWorld;
// water (water.glsl): each corner's brightness - with its smooth lighting's
// occlusion - for its shores
layout(location = 15) out vec4 waterLights;
layout(location = 16) out vec4 waterWeights;
layout(location = 17) out vec4 waterHeights;
// still water's wind (water.glsl): its broad fields at this corner, and 1
// where they were worked out
layout(location = 18) out vec4 waterWarps;
layout(location = 19) out vec4 waterGusts;
layout(location = 20) out float waterWindSet;
// a pack's hooks' own (mcme_hook_vertex_globals.glsl) are numbered from 18, as
// in vanilla's terrain.vsh

#define Sampler0 u_BlockTex
#include <minecraft:objmc_tools.glsl>
#include <minecraft:water_corner.glsl>
// the water's, for its wind (waterWindHere), without what needs derivatives;
// its clock the fragment shader's, the light map's (mcme_clock.glsl)
#define FLUID_VERTEX
#include <minecraft:mcme_lite.glsl>
#include <minecraft:mcme_clock.glsl>
#include <minecraft:fluid.glsl>
#include <minecraft:water_config.glsl>
#include <minecraft:water.glsl>

// The pack's own terrain features, as in vanilla's terrain.vsh. Sodium knows
// positions only within a region of 128 x 64 x 128 blocks, and its clock is
// milliseconds since the region was made.
#define MCME_SODIUM
#define MCME_REGION vec3(128.0, 64.0, 128.0)
#define MCME_MODELVIEW u_ModelViewMatrix
#define MCME_PROJECTION u_ProjectionMatrix
#define MCME_SECONDS (float(u_CurrentTime) / 1000.0)
#define MCME_WORLD_POS (_vert_position + _get_draw_translation(_draw_id))
// regions lie on the world's grid of 128 x 64 x 128 blocks, so this matches
// vanilla's
#define MCME_WORLD_POS_64 (_vert_position + mod(_get_draw_translation(_draw_id), 64.0))
#define MCME_SECTION_CENTRE (translation + 8.0)
#define MCME_FOG_DISTANCE(p) v_FragDistance = getFragDistance(p)
#include <minecraft:mcme_hook_vertex_globals.glsl>

uvec3 _get_relative_chunk_coord(uint pos) {
    // Packing scheme is defined by LocalSectionIndex
    return uvec3(pos) >> uvec3(5u, 0u, 2u) & uvec3(7u, 3u, 7u);
}

vec3 _get_draw_translation(uint pos) {
    return _get_relative_chunk_coord(pos) * vec3(16.0);
}

void main() {
    _vert_init();

    // Transform the chunk-local vertex position into world model space
    vec3 translation = u_RegionOffset + _get_draw_translation(_draw_id);
    // relative to the camera: from Sodium 0.9.4 without its offset within its block
    Pos = (_vert_position + translation) - u_CameraOffset;
    fluidWorld = MCME_WORLD_POS_64;
    waterCorner(gl_VertexIndex, _vert_color.rgb, _vert_position.y, waterLights, waterWeights, waterHeights);
    waterWarps = vec4(0.0);
    waterGusts = vec4(0.0);
    waterWindSet = 0.0;
    if (waterWindHere(u_BlockTex, _vert_tex_diffuse_coord, Pos)) {
        waterWindFields(fluidWorld.xz, mcmeClockSeconds(u_LightTex), waterWarps, waterGusts);
        waterWindSet = 1.0;
    }

    vertexColor = _vert_color;
    lightColor = mcmeLightmap(u_LightTex, _vert_tex_light_coord);     // without the clock in it
    v_TexCoord = (_vert_tex_diffuse_coord_bias * u_TexCoordShrink) + _vert_tex_diffuse_coord; // FMA for precision
    texCoord2 = v_TexCoord;
    noshadow = 0;
    maxLod = 0;
    blendTexture = 0;
    texRect = vec4(0.0);

    // objmc, in Sodium's terms. A carrier's texture coordinate is read before
    // Sodium's shrink: its rounding keeps it inside the pointer pixel.
#define UV0 _vert_tex_diffuse_coord
#define OBJMC_UV_BIAS _vert_tex_diffuse_coord_bias
#define Position _vert_position
#define OBJMC_SECTION_OFFSET (translation - u_CameraOffset)
#define texCoord v_TexCoord
#define GameTime 0.0
#define BLOCK
#include <minecraft:objmc_main.glsl>
#include <minecraft:mcme_hook_vertex_main.glsl>
#undef texCoord

    v_FragDistance = getFragDistance(Pos);

    int chunkId = int(_draw_id);
    int chunkFade = texelFetch(u_SectionTimeInfo, int((u_RegionID * 256u) + uint(chunkId))).r;
    float fade = clamp(float(u_CurrentTime - chunkFade) * u_FadePeriodInv, 0.0, 1.0);
    v_fadeFactor = (chunkFade < 0) ? 1.0 : fade;

    // Transform the vertex position into model-view-projection space
    gl_Position = u_ProjectionMatrix * u_ModelViewMatrix * vec4(Pos, 1.0);
#include <minecraft:mcme_hook_vertex_end.glsl>
}
