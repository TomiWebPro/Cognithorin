#version 460 core
#include <flutter/runtime_effect.glsl>
precision highp float;

// The dark room behind the strands: one soft shaft of light with drifting haze.
uniform vec2 uSize;
uniform float uTime;
uniform float uGlow;

out vec4 fragColor;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5); }

float noise(vec2 p) {
  vec2 i = floor(p), f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
             mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void main() {
  vec2 at = FlutterFragCoord().xy;
  vec2 u = vec2(at.x / uSize.x, 1.0 - at.y / uSize.y);
  float wide = uSize.x / uSize.y;
  vec2 from = vec2(wide * 0.86, 1.35);
  vec2 dir = normalize(vec2(wide * 0.5, 0.34) - from);
  vec2 rel = vec2(u.x * wide, u.y) - from;
  float along = dot(rel, dir), across = dot(rel, vec2(-dir.y, dir.x));
  float w = (0.035 + along * 0.105) * clamp(wide * 1.05, 0.4, 1.0);
  float edge = exp(-pow(abs(across) / w, 2.2));
  float haze = 0.55 * noise(vec2(along * 2.2 - uTime * 0.05, across * 5.0 + uTime * 0.03)) +
               0.30 * noise(vec2(along * 5.0 - uTime * 0.08, across * 11.0)) +
               0.15 * noise(vec2(along * 11.0, across * 23.0 - uTime * 0.06));
  float rays = 0.8 + 0.2 * noise(vec2(across / w * 5.0, uTime * 0.04));
  vec2 mid = u - vec2(0.45, 0.5);
  float c = 0.062 * edge * exp(-along * 1.55) * (0.45 + 1.1 * haze) * rays * uGlow +
            0.0018 * exp(-dot(mid, mid) * 5.0);
  vec2 off = u - vec2(0.5);
  c *= 1.0 - 0.9 * dot(off, off);
  c = c * (2.51 * c + 0.03) / (c * (2.43 * c + 0.59) + 0.14);
  c = pow(clamp(c, 0.0, 1.0), 1.0 / 2.2);
  // A little grain keeps the very dark steps from showing as bands.
  c += (fract(52.9829 * fract(dot(at, vec2(0.06711056, 0.00583715)))) - 0.5) * 0.013;
  fragColor = vec4(vec3(clamp(c, 0.0, 1.0)), 1.0);
}
