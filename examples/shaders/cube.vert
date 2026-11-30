// examples/shaders/cube.vert -- puts each corner of the cube on the screen
// and gives the fragment shader its color and its normal.
#version 450

layout(set = 0, binding = 0) uniform Scene {
    mat4 projection;   // the camera and the perspective
    mat4 model;        // the turn of the cube
} scene;

layout(location = 0) in vec3 position;
layout(location = 1) in vec3 normal;
layout(location = 2) in vec3 color;

layout(location = 0) out vec3 fragmentColor;
layout(location = 1) out vec3 fragmentNormal;

void main() {
    gl_Position = scene.projection * scene.model * vec4(position, 1.0);
    fragmentColor = color;
    fragmentNormal = mat3(scene.model) * normal;
}
