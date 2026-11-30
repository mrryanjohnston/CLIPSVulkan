// examples/shaders/cube.frag -- the color of a face with the light of 1 lamp.
#version 450

layout(location = 0) in vec3 fragmentColor;
layout(location = 1) in vec3 fragmentNormal;
layout(location = 0) out vec4 outColor;

void main() {
    vec3 lamp = normalize(vec3(0.4, 0.7, 1.0));
    float light = 0.25 + 0.75 * max(dot(normalize(fragmentNormal), lamp), 0.0);
    outColor = vec4(fragmentColor * light, 1.0);
}
