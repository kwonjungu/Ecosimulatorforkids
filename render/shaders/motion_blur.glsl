#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, rgba16f) writeonly image2D color_image;
layout(set = 0, binding = 1, rg16f) readonly image2D velocity_image;

struct Params {
	float blur_strength;
	float max_length_frac;
	float enabled;
	float padding;
};

layout(push_constant) uniform Params {
	Params params;
} pc;

void main() {
	ivec2 coords = ivec2(gl_GlobalInvocationID.xy);
	ivec2 viewport = imageSize(color_image);
	if (coords.x >= viewport.x || coords.y >= viewport.y) {
		return;
	}
	vec4 source_color = imageLoad(color_image, coords);
	if (pc.params.enabled < 0.5) {
		imageStore(color_image, coords, source_color);
		return;
	}
	vec2 velocity = imageLoad(velocity_image, coords).rg;
	float speed = length(velocity);
	if (speed < 0.0001) {
		imageStore(color_image, coords, source_color);
		return;
	}
	float max_length = min(pc.params.max_length_frac, 0.015);
	if (max_length <= 0.0 || pc.params.blur_strength <= 0.0) {
		imageStore(color_image, coords, source_color);
		return;
	}
	vec2 direction = velocity / speed;
	vec2 pixel_step = direction * max_length * vec2(float(viewport.x), float(viewport.y));
	float strength = clamp(pc.params.blur_strength, 0.0, 0.5);
	int sample_count = 9;
	vec4 accumulated = source_color;
	float total_weight = 1.0;
	for (int i = -4; i <= 4; i++) {
		if (i == 0) {
			continue;
		}
		float t = float(i) / 4.0;
		float weight = (1.0 - abs(t) * 0.5) * strength;
		ivec2 sample_coords = clamp(coords + ivec2(round(pixel_step * t)), ivec2(0), viewport - ivec2(1));
		accumulated += imageLoad(color_image, sample_coords) * weight;
		total_weight += weight;
	}
	imageStore(color_image, coords, accumulated / total_weight);
}
