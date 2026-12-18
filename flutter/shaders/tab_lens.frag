#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uCenter;
uniform float uWidth;
uniform float uHeight;
uniform float uLift;
uniform vec3 uSurface;
uniform sampler2D uTabs;
out vec4 fragColor;

vec4 tab(vec2 point) {
    vec2 uv = point / uSize;
    if (uv.y < 0.0 || uv.y > 1.0 || uv.x < 0.0 || uv.x > 1.0) return vec4(0.0);
    return texture(uTabs, uv);
}

void main() {
    vec2 pos = FlutterFragCoord().xy;
    vec2 p = pos - vec2(uCenter, uSize.y * 0.5);
    float radius = min(uWidth, uHeight) * 0.5;
    float axis = max(0.0, uWidth * 0.5 - radius);
    vec2 q = p - vec2(clamp(p.x, -axis, axis), 0.0);
    float depth = radius - length(q);
    vec2 normal = q / max(length(q), 0.001);
    float rim = (1.0 - smoothstep(0.0, 10.0, depth)) * uLift;
    // A gently magnified center and a steeper, dispersive curved edge.
    vec4 color = tab(pos);
    if (depth > 0.0) {
        vec2 samplePos = pos - p * (0.027 * uLift) - normal * (3.6 * rim);
        vec4 glass = tab(samplePos);
        if (rim > 0.001) {
            vec2 split = normal * (0.8 * rim);
            vec4 red = tab(samplePos - split);
            vec4 blue = tab(samplePos + split);
            float a = max(glass.a, max(red.a, blue.a));
            vec3 gap = vec3(a) - vec3(red.a, glass.a, blue.a);
            vec3 rgb = vec3(red.r, glass.g, blue.b) + uSurface * gap;
            glass = mix(glass, vec4(rgb, a), 0.7);
        }
        color = mix(color, glass, smoothstep(0.0, 1.2, depth));
    }
    fragColor = color;
}
