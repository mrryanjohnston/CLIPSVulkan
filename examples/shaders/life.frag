// examples/shaders/life.frag -- the color of a cell: a square with a dark
// edge, and a color that changes with the place of the cell in the grid.
#version 450

layout(location = 0) in vec2 corner;
layout(location = 1) in vec2 place;
layout(location = 0) out vec4 outColor;

void main() {
    vec2 edge = min(corner, 1.0 - corner);
    float inside = smoothstep(0.04, 0.12, min(edge.x, edge.y));
    vec3 color = vec3(0.25 + 0.75 * place.x, 0.85 - 0.35 * place.y, 0.35 + 0.5 * place.y);
    outColor = vec4(color * (0.25 + 0.75 * inside), 1.0);
}
