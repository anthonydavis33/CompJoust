class_name CosmeticShaders
extends RefCounted
## Materials for premium cosmetics that move (item.json "shader"). Visual only.
##   void  - near-black, unsaturated pixels show a starfield fixed in WORLD space, so stars
##           slide through the rider's silhouette as it moves (Void Walker)
##   neon  - bright saturated pixels pulse, with a wave running along the armor
##   smoke - pixels wobble by up to 1 art px and dark wisps flicker, stepped at 10 fps so it
##           stays pixel-art crisp

const _COMMON := """
shader_type canvas_item;
varying vec2 world;
void vertex() { world = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy; }
float h21(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h21(i), h21(i + vec2(1, 0)), f.x), mix(h21(i + vec2(0, 1)), h21(i + vec2(1, 1)), f.x), f.y);
}
"""

const _VOID := _COMMON + """
void fragment() {
	vec4 c = texture(TEXTURE, UV);
	float mx = max(c.r, max(c.g, c.b));
	float sat = mx - min(c.r, min(c.g, c.b));
	if (c.a > 0.5 && mx < 0.2 && sat < 0.12) {
		vec2 px = floor(world * 2.0);  // art-pixel cells in world space
		float neb = vnoise(px * 0.06 + vec2(TIME * 0.05, 0.0));
		vec3 col = mix(vec3(0.02, 0.0, 0.07), vec3(0.20, 0.06, 0.36), neb * neb);
		float s = h21(px);
		if (s > 0.975) {
			float tw = 0.55 + 0.45 * sin(TIME * 3.0 + s * 60.0);
			col = mix(col, vec3(1.0, 0.95, 0.85), tw);
		} else if (s > 0.955) {
			col += vec3(0.25, 0.22, 0.45) * (0.5 + 0.5 * sin(TIME * 2.0 + s * 40.0));
		}
		c.rgb = col;
	}
	COLOR = c * COLOR;
}
"""

const _NEON := _COMMON + """
void fragment() {
	vec4 c = texture(TEXTURE, UV);
	float mx = max(c.r, max(c.g, c.b));
	float sat = mx - min(c.r, min(c.g, c.b));
	if (c.a > 0.5 && sat > 0.3 && mx > 0.55) {
		float wave = 0.5 + 0.5 * sin(TIME * 5.0 - world.x * 0.35 - world.y * 0.2);
		c.rgb = min(vec3(1.0), c.rgb * (1.0 + 0.7 * wave) + vec3(0.15) * wave);
	}
	COLOR = c * COLOR;
}
"""

const _SMOKE := _COMMON + """
void fragment() {
	float t = floor(TIME * 10.0);
	vec2 cell = floor(world * 2.0);
	vec2 wob = vec2(vnoise(cell * 0.35 + vec2(t * 0.7, 0.0)), vnoise(cell * 0.35 + vec2(0.0, t * 0.9))) - 0.5;
	vec2 uv = UV + round(wob * 2.2) * TEXTURE_PIXEL_SIZE;
	vec4 c = texture(TEXTURE, uv);
	float lum = dot(c.rgb, vec3(0.3, 0.59, 0.11));
	float wisp = vnoise(cell * 0.25 - vec2(0.0, t * 0.6));
	if (lum < 0.45) {
		c.rgb = mix(c.rgb, vec3(0.32, 0.32, 0.36), smoothstep(0.55, 0.85, wisp) * 0.6);
		c.a *= step(0.12, wisp + 0.25);
	}
	COLOR = c * COLOR;
}
"""

static var _mats := {}


## The material for a shader name, or null for none / unknown.
static func material(name: String) -> ShaderMaterial:
	if name == "":
		return null
	if not _mats.has(name):
		var code: String = {"void": _VOID, "neon": _NEON, "smoke": _SMOKE}.get(name, "")
		if code == "":
			_mats[name] = null
		else:
			var sh := Shader.new()
			sh.code = code
			var m := ShaderMaterial.new()
			m.shader = sh
			_mats[name] = m
	return _mats[name]
