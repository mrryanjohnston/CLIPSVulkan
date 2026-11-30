// examples/shaders/life.vert -- draws 1 square for each cell that is alive.
// The draw has 6 corners and 1 instance for each cell. The instance gives
// the column and the row of the cell.
#version 450

layout(push_constant) uniform Grid {
    vec2 size;   // the number of columns and of rows
} grid;

layout(location = 0) in vec2 cell;

layout(location = 0) out vec2 corner;
layout(location = 1) out vec2 place;

const vec2 corners[6] = vec2[6](
    vec2(0.0, 0.0), vec2(1.0, 0.0), vec2(1.0, 1.0),
    vec2(0.0, 0.0), vec2(1.0, 1.0), vec2(0.0, 1.0));

void main() {
    corner = corners[gl_VertexIndex];
    place = cell / grid.size;
    gl_Position = vec4((cell + corner) / grid.size * 2.0 - 1.0, 0.0, 1.0);
}
