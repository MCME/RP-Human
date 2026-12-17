#version 330
#extension GL_ARB_separate_shader_objects : require

// 26.4's copy of the shader base's terrain.vsh (the pack's overlay mc26_4,
// see pack.mcmeta), made from 26.3's (mc26_3). 26.4 feeds terrain no vertex
// attributes: each vertex is read from TerrainVertexBuffer by its index
// (decodeTerrainVertex, as vanilla 26.4's terrain.vsh decodes it). Main puts
// what it reads into Position, Color, UV0 and UV2, as 26.3 had them, so the
// includes and the packs' hooks read them as before. Keep it in step with
// the 26.2 one in assets/ and 26.3's.

// this is 26.4 or newer (shader_base.overlay_defines), for the includes
#define MCME_MC_26_4

#include <minecraft:fog.glsl>
#include <minecraft:globals.glsl>
#include <minecraft:projection.glsl>
#include <minecraft:terrainglobals.glsl>
#ifndef MULTIDRAW_TERRAIN
    #include <minecraft:chunksection.glsl>
#endif

#ifdef MULTIDRAW_TERRAIN
layout(location = 0) in ivec3 ChunkPosition;
layout(location = 1) in float ChunkVisibility;
layout(location = 2) in ivec2 BufferStartOffsets;
#endif

// every section's faces: per face its block position, colour, brightness and
// light; per baked quad its corners' offsets and texture coordinates
uniform usamplerBuffer TerrainVertexBuffer;

// the vertex as 26.3's attributes gave it, filled first thing in main:
// Position from the section's corner, Color the face's tint times the
// corner's brightness (shade and ambient occlusion) with alpha 1, UV0 the
// atlas coordinates, UV2 the block and sky light as 0-240 (light level * 16)
vec3 Position;
vec4 Color;
vec2 UV0;
ivec2 UV2;

uniform sampler2D Sampler0;
#ifndef OIT_ALPHA_ONLY
uniform sampler2D Sampler2;
#endif

layout(location = 0) out float sphericalVertexDistance;
layout(location = 1) out float cylindricalVertexDistance;
layout(location = 2) out vec4 vertexColor;
layout(location = 3) out float chunkVisibility;

layout(location = 4) out vec4 lightColor;
layout(location = 5) out vec2 texCoord;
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
// water (water.glsl): each corner's brightness, for its shores
layout(location = 15) out vec4 waterLights;
layout(location = 16) out vec4 waterWeights;
layout(location = 17) out vec4 waterHeights;
// still water's wind (water.glsl): its broad fields at this corner, and 1
// where they were worked out
layout(location = 18) out vec4 waterWarps;
layout(location = 19) out vec4 waterGusts;
layout(location = 20) out float waterWindSet;

// vanilla 26.4's decodeVertex: a face is PER_FACE_INCREMENT texels (its
// block position, colour, each corner's brightness and light), its baked quad
// PER_BAKED_FACE_INCREMENT (each corner's offset and texture coordinates)
vec3 terrainCell(int packed) {
    return vec3((packed & 0xFF) - 7, ((packed >> 8) & 0xFF) - 7, ((packed >> 16) & 0xFF) - 7) / 15.0;
}

vec4 terrainUnorm(uint packed) {
    return vec4((packed & 0xFFu), ((packed >> 8u) & 0xFFu), ((packed >> 16u) & 0xFFu), ((packed >> 24u) & 0xFFu)) / 255.0;
}

void decodeTerrainVertex(ivec2 offsets, int vertexID) {
    int corner = vertexID & 3;
    int start = offsets.x + (vertexID >> 2) * PER_FACE_INCREMENT;
    uvec4 face1 = texelFetch(TerrainVertexBuffer, start);
    uvec4 face2 = texelFetch(TerrainVertexBuffer, start + 1);

    float brightness = float((face1.z >> (8u * uint(corner))) & 0xFFu) / 255.0;
    uint light = (((corner >> 1) == 1 ? face2.x : face1.w) >> (16u * (uint(corner) & 1u))) & 0xFFFFu;

    int baked = offsets.y + int(face2.y) * PER_BAKED_FACE_INCREMENT + corner * PER_BAKED_FACE_VERTEX_INCREMENT;
    vec4 corner1 = uintBitsToFloat(texelFetch(TerrainVertexBuffer, baked));
    float v = uintBitsToFloat(texelFetch(TerrainVertexBuffer, baked + 1).r);

    Position = terrainCell(int(face1.x)) + corner1.xyz;
    Color = vec4(terrainUnorm(face1.y).yzw * brightness, 1.0);
    UV0 = vec2(corner1.w, v);
    // stored as a byte each, light level * 16 (0-240), as 26.3's UV2 had it
    UV2 = ivec2(round(terrainUnorm(light).xy * 255.0));
}

#include <minecraft:objmc_tools.glsl>
#include <minecraft:water_corner.glsl>
// the water's, for its wind (waterWindHere), without what needs derivatives
#define FLUID_VERTEX
#include <minecraft:mcme_lite.glsl>
#include <minecraft:mcme_clock.glsl>
#include <minecraft:fluid.glsl>
#include <minecraft:water_config.glsl>
#include <minecraft:water.glsl>

#define MCME_MODELVIEW ModelViewMat
#define MCME_PROJECTION ProjMat
#define MCME_SECONDS (GameTime * 1200.0)
#define MCME_WORLD_POS (Position + vec3(ChunkPosition))
#define MCME_WORLD_POS_64 (Position + vec3(ChunkPosition & 63))
#define MCME_SECTION_CENTRE (vec3(ChunkPosition - CameraBlockPos) + 8.0)
#define MCME_FOG_DISTANCE(p) sphericalVertexDistance = fog_spherical_distance(p); cylindricalVertexDistance = fog_cylindrical_distance(p)
#include <minecraft:mcme_hook_vertex_globals.glsl>

#ifdef OIT_ALPHA_ONLY
// no lightmap in these passes, nor needed: only alpha counts. A hook's look-up
// in it reads white, so hooks needn't know of these passes.
#define minecraft_sample_lightmap(lightMap, uv) vec4(1.0)
#else
vec4 minecraft_sample_lightmap(sampler2D lightMap, ivec2 uv) {
    // without the clock in it (mcme_clock.glsl); light level n is n*16, its texel centre n/16 + 0.5/16, as vanilla samples it
    return mcmeLightmap(lightMap, clamp(uv / 256.0 + 0.5 / 16.0, vec2(0.5 / 16.0), vec2(15.5 / 16.0)));
}
#endif

void main() {
    decodeTerrainVertex(BufferStartOffsets, gl_VertexIndex);
    texCoord2 = UV0;
    transition = 0;
    isCustom = 0;
    noshadow = 0;
    maxLod = 0;
    blendTexture = 0;
    texRect = vec4(0.0);
    Pos = Position + (ChunkPosition - CameraBlockPos) + CameraOffset;
    fluidWorld = MCME_WORLD_POS_64;
    waterCorner(gl_VertexIndex, Color.rgb, Position.y, waterLights, waterWeights, waterHeights);
    waterWarps = vec4(0.0);
    waterGusts = vec4(0.0);
    waterWindSet = 0.0;
    if (waterWindHere(Sampler0, UV0, Pos)) {
        waterWindFields(fluidWorld.xz, MCME_SECONDS, waterWarps, waterGusts);
        waterWindSet = 1.0;
    }
    vertexColor = Color;
#ifdef OIT_ALPHA_ONLY
    lightColor = vec4(1.0);     // no lightmap in these passes, nor needed: only alpha counts
#else
    lightColor = minecraft_sample_lightmap(Sampler2, UV2);
#endif
    texCoord = UV0;

    //objmc
    #define BLOCK
    #include <minecraft:objmc_main.glsl>
    #include <minecraft:mcme_hook_vertex_main.glsl>

    gl_Position = ProjMat * ModelViewMat * vec4(Pos, 1.0);
    sphericalVertexDistance = fog_spherical_distance(Pos);
    cylindricalVertexDistance = fog_cylindrical_distance(Pos);

    // a section that has just loaded fades in, as in vanilla 26.3 and 26.4
    const float chunkFullyVisibleRange = 16.0;
    chunkVisibility = mix(1.0, ChunkVisibility, clamp((length(Pos) - chunkFullyVisibleRange) / chunkFullyVisibleRange, 0.0, 1.0));
    #include <minecraft:mcme_hook_vertex_end.glsl>
}
