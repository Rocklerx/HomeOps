#version 460 core
#include <flutter/runtime_effect.glsl>

precision mediump float;

// HomeOps Liquid Glass: the page behind a glass bar is shown clear in the
// middle and bent like a lens along the rounded edge, with a slight colour
// split at the rim and a colour boost. Used as a backdrop filter
// (ImageFilter.shader, Impeller only); all sizes in physical pixels.

// Set by the engine: size of the backdrop texture.
uniform vec2 uSize;
// Top-left corner and size of the glass within the backdrop texture.
uniform vec2 uOrigin;
uniform vec2 uGlass;
uniform float uRadius;
// Width of the bent rim and how far content is shifted at the very edge.
uniform float uBand;
uniform float uAmount;
// Colour split at the rim (0 = none, 0.1 = subtle).
uniform float uDispersion;
// Colour boost of what is seen through the glass (1 = unchanged).
uniform float uSaturation;
// Readable tab bar on clear glass: a small, soft-edged blur of the page only
// right behind each icon and label. uTabs = number of tabs side by side (0 =
// not a tab bar); uLabel = half width and half height of the area behind one
// icon + label; uFeather = width of its soft edge; uLegible = blur radius
// (Gaussian sigma, 0 = off); uTone = a slight lightening (> 0) or darkening
// (< 0) in the same area.
uniform float uTabs;
uniform vec2 uLabel;
uniform float uFeather;
uniform float uLegible;
uniform float uTone;
// Set by the engine: the backdrop.
uniform sampler2D uTexture;

out vec4 fragColor;

// Signed distance to a rounded rectangle centred at the origin (negative
// inside).
float sdRoundRect(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + vec2(r);
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

vec4 sampleAt(vec2 px) {
  vec2 uv = clamp(px / uSize, vec2(0.0), vec2(1.0));
  // Since Flutter 3.47 the OpenGL ES backend stores the page top-down like
  // Vulkan and Metal. The flip that older releases needed now mirrored the
  // page: a bar at the bottom showed the top of the screen (found on the
  // owner's phone in 1.3.0). The macro is defined only on releases without
  // the old orientation, so the flip stays only where it is still needed.
#if defined(IMPELLER_TARGET_OPENGLES) && !defined(IMPELLER_OPENGLES_UNFLIPPED_DEPRECATED)
  uv.y = 1.0 - uv.y;
#endif
  return texture(uTexture, uv);
}

// Small, soft Gaussian blur around px: 7 x 7 samples half a sigma apart, out
// to 1.5 sigma. (1.4.0 used 5 x 5 samples 0.8 sigma apart, which showed as
// steps and faint copies of the page: "pixelated".)
vec4 blurAt(vec2 px, float sigma) {
  float h = 0.5 * sigma;
  vec4 sum = vec4(0.0);
  float wsum = 0.0;
  for (int j = -3; j <= 3; j++) {
    for (int i = -3; i <= 3; i++) {
      float w = exp(-0.125 * float(i * i + j * j));
      sum += w * sampleAt(px + vec2(float(i), float(j)) * h);
      wsum += w;
    }
  }
  return sum / wsum;
}

// 1 behind the icon + label of the nearest tab, fading to 0 over uFeather.
float labelMask(vec2 p, vec2 glass) {
  float w = glass.x / uTabs;
  float i = clamp(floor(p.x / w), 0.0, uTabs - 1.0);
  vec2 q = p - vec2((i + 0.5) * w, glass.y * 0.5);
  float sd = sdRoundRect(q, uLabel, min(uLabel.x, uLabel.y) * 0.6);
  return 1.0 - smoothstep(0.0, uFeather, sd);
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 origin = uOrigin;
  // If the engine hands over only the area under the glass, the glass
  // starts at the texture's corner.
  if (origin.x + uGlass.x > uSize.x + 1.0 || origin.y + uGlass.y > uSize.y + 1.0) {
    origin = vec2(0.0);
  }
  vec2 halfSize = uGlass * 0.5;
  vec2 p = frag - origin - halfSize;
  float r = min(uRadius, min(halfSize.x, halfSize.y));
  float sd = sdRoundRect(p, halfSize, r);

  // Lens rim: inside a band along the edge the content is shifted outward
  // along the edge normal, more strongly towards the edge (circular
  // profile), so the rim shows the content just outside the glass, bent.
  vec2 offset = vec2(0.0);
  if (uBand > 0.0 && sd < 0.0 && -sd < uBand) {
    float t = 1.0 - (-sd) / uBand;
    float d = (1.0 - sqrt(max(1.0 - t * t, 0.0))) * uAmount;
    vec2 e = vec2(1.0, 0.0);
    vec2 g = vec2(
      sdRoundRect(p + e.xy, halfSize, r) - sdRoundRect(p - e.xy, halfSize, r),
      sdRoundRect(p + e.yx, halfSize, r) - sdRoundRect(p - e.yx, halfSize, r));
    float gl = length(g);
    if (gl > 0.0001) {
      offset = (g / gl) * d;
    }
  }

  vec4 c;
  if (uDispersion > 0.0 && dot(offset, offset) > 0.0) {
    vec4 mid = sampleAt(frag + offset);
    c = vec4(
      sampleAt(frag + offset * (1.0 + uDispersion)).r,
      mid.g,
      sampleAt(frag + offset * (1.0 - uDispersion)).b,
      mid.a);
  } else {
    c = sampleAt(frag + offset);
  }
  if (uTabs > 0.5 && uLegible > 0.0) {
    float m = labelMask(frag - origin, uGlass);
    if (m > 0.002) {
      c = mix(c, blurAt(frag + offset, uLegible), m);
      if (uTone > 0.0) {
        c.rgb = mix(c.rgb, vec3(c.a), uTone * m);
      } else {
        c.rgb *= 1.0 + uTone * m;
      }
    }
  }
  float l = dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
  c.rgb = clamp(mix(vec3(l), c.rgb, uSaturation), 0.0, 1.0);
  fragColor = c;
}
