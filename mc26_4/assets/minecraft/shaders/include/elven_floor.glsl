// 26.4's copy of assets/minecraft/shaders/include/elven_floor.glsl, translated by ResourcePackScripts' shader_base.py: don't edit it.
#ifndef MCME_ELVEN_FLOOR_GLSL
#define MCME_ELVEN_FLOOR_GLSL
// The elven floors (diamond_block, gold_block): one picture, ELVEN_FLOOR_BLOCKS blocks wide
// and deep, laid over the world, so that its seams and tracery run on from
// block to block. The picture is the block's own texture, with a border of one
// block that repeats its other side, so that nothing else bleeds in at its
// edges from afar; the block's model shows its first block, and the vertex
// shader moves that to the block's own place in the world. Nothing is worked out per pixel, and the game's own
// sampling and mipmaps work as for any texture. Without this shader (an Iris
// shader pack, an item) every block shows that first block: plain carved stone.
//
// The four corners of the picture's first block are told by the 4x4 texels
// below and right of each: the lowest two bits of their red, green and blue -
// at most 3 steps in 255 - hold a first code, the corner's number (1 for +x,
// 2 for +z), and codes that follow from it. floor_install.py writes them:
// after changing the texture, run it again.
//
// Needs fluid.glsl (fluidHash). To move the whole pattern over the world, set
// ELVEN_FLOOR_MOVE (whole blocks, x and z).

#define ELVEN_FLOOR_BLOCKS 32       // as the picture, without its border; 2, 4, 8, 16, 32 or 64
#define ELVEN_FLOOR_PIXELS 16       // the picture's pixels per block
#define ELVEN_FLOOR_MOVE ivec2(0, 0)

int elvenFloorCode(sampler2D atlas, ivec2 t) {
    ivec3 c = ivec3(texelFetch(atlas, t, 0).rgb * 255.0 + 0.5) & 3;
    return (c.r << 4) | (c.g << 2) | c.b;
}

// How far to move a vertex's texture coordinate uv: 0 on every other block.
// world is its position, mod 64 blocks.
vec2 elvenFloorShift(sampler2D atlas, vec2 uv, vec3 world) {
    ivec2 size = textureSize(atlas, 0);
    ivec2 t = min(ivec2(floor(uv * vec2(size) + 0.5)), size - 4);
    if (elvenFloorCode(atlas, t) != 45) return vec2(0.0);
    int corner = elvenFloorCode(atlas, t + ivec2(1, 0));
    if (corner > 3) return vec2(0.0);
    for (int i = 2; i < 16; i++) {
        if (elvenFloorCode(atlas, t + ivec2(i & 3, i >> 2)) != int(fluidHash(ivec4(i, corner, 932, 0)) >> 26u)) return vec2(0.0);
    }
    ivec2 block = ivec2(floor(world.xz + 0.5)) - ivec2(corner & 1, corner >> 1) + ELVEN_FLOOR_MOVE;
    return vec2((block & (ELVEN_FLOOR_BLOCKS - 1)) * ELVEN_FLOOR_PIXELS) / vec2(size);
}
#endif
