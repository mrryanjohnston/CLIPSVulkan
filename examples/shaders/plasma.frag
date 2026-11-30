// examples/shaders/plasma.frag -- waves of color that move with the time
// and bend around the pointer.
#version 450

layout(push_constant) uniform Scene {
    vec2 size;      // the width and the height of the window in pixels
    vec2 pointer;   // the position of the pointer in pixels
    float time;     // seconds
    float tempo;    // the speed of the colors
} scene;

layout(location = 0) out vec4 outColor;

void main() {
    vec2 p = (gl_FragCoord.xy * 2.0 - scene.size) / scene.size.y;
    vec2 m = (scene.pointer * 2.0 - scene.size) / scene.size.y;
    float t = scene.time;
    float wave = sin(p.x * 3.0 + t)
               + sin(p.y * 4.0 - t * 1.3)
               + sin((p.x + p.y) * 2.5 + t * 0.7)
               + sin(length(p - m) * 9.0 - t * 2.5);
    vec3 color = 0.5 + 0.5 * cos(wave * 1.2 + t * scene.tempo + vec3(0.0, 2.1, 4.2));
    float glow = 0.12 / (0.12 + dot(p - m, p - m));
    outColor = vec4(color * (0.75 + 0.25 * glow) + glow * 0.15, 1.0);
}
