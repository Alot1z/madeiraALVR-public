// SPDX-License-Identifier: GPL-3.0-only

#include <metal_stdlib>
using namespace metal;

kernel void stereo_sbs(
    texture2d<half, access::read> leftEye [[texture(0)]],
    texture2d<half, access::read> rightEye [[texture(1)]],
    texture2d<half, access::write> output [[texture(2)]],
    uint2 position [[thread_position_in_grid]]) {
    if (position.x >= output.get_width() || position.y >= output.get_height()) {
        return;
    }

    const uint eyeWidth = leftEye.get_width();
    const half4 pixel = position.x < eyeWidth
        ? leftEye.read(position)
        : rightEye.read(uint2(position.x - eyeWidth, position.y));
    output.write(pixel, position);
}
