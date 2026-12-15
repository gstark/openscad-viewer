// The Swift package compiles this small library once per viewport at runtime.
let shaderSource = """
  #include <metal_stdlib>
  using namespace metal;

  struct View {
      float3x3 basis;
      float4 centerRadius;
      float2 scale;
      float4 options; // perspective, appearance (-1 paper, 0 light, 1 dark), edges, grid
      float4 plane;
  };

  struct ClippedSurface {
      float4 position [[position]];
      float3 normal [[flat]];
      float3 barycentric;
      float4 material [[flat]];
      float distance;
      float clip [[clip_distance]] [1];
  };

  vertex ClippedSurface modelVertex(uint id [[vertex_id]], device const float3 *points [[buffer(0)]],
                             constant View &view [[buffer(1)]], device const uchar4 *colors [[buffer(2)]]) {
      uint base = id - id % 3;
      float3 p = view.basis * ((points[id] - view.centerRadius.xyz) / view.centerRadius.w);
      float3 a = points[base];
      float3 normal = cross((points[base+1] - a) / view.centerRadius.w,
                            (points[base+2] - a) / view.centerRadius.w);
      normal *= rsqrt(max(dot(normal,normal), 1e-30f));
      float w = 1.0 - p.z * view.options.x;
      float2 xy = p.xy * view.scale;
      float3 bary = 0;
      bary[id % 3] = 1;
      // Clip before rasterization so the depth-only and color passes agree.
      float cut = dot(view.plane, float4(points[id], 1));
      return {float4(xy, (1.002 - p.z) * 0.498, w), view.basis * normal, bary,
              float4(colors[id / 3]) / 255.0, cut, {cut}};
  }

  struct Surface {
      float4 position [[position]];
      float3 normal [[flat]];
      float3 barycentric;
      float4 material [[flat]];
      float distance;
  };

  fragment float4 modelFragment(Surface in [[stage_in]], bool front [[front_facing]],
                                constant View &view [[buffer(1)]], constant float &opacity [[buffer(2)]]) {
      float3 n = in.normal;
      if (!front) n = -n;
      float3 key = normalize(float3(-0.47, 0.82, 0.48));
      float diffuse = saturate(dot(n, key)) * 0.63 + (n.y * 0.5 + 0.5) * 0.24;
      float3 color = mix(float3(0.075, 0.245, 0.42), float3(0.49, 0.86, 1.0), diffuse);
      if (in.material.a > 0) {
          color = in.material.rgb * (0.63 + 0.55 * diffuse);
          // Keep the silhouette of a dark transparent shell visible in Dark Mode.
          color += max(view.options.y, 0.0) * 0.29 * pow(1.0 - opacity, 2.0);
      }
      color += 0.14 * pow(saturate(dot(n, normalize(key + float3(0,0,1)))), 18.0);
      color += float3(0.12,0.18,0.20) * pow(1.0 - saturate(n.z), 4.0);
      if (view.options.z > 0) {
          float3 d = in.barycentric / max(fwidth(in.barycentric), 0.00001);
          color *= mix(0.36, 1.0, smoothstep(0.25, 1.45, min(d.x, min(d.y, d.z))));
      }
      if (view.options.y < 0) {
          // Keep pale parts distinct from the white page while preserving their hue.
          color *= min(1.0, 0.93 / max(0.001, max(color.r, max(color.g, color.b))));
      }
      if (any(view.plane.xyz != 0)) {
          if (!front) color *= float3(0.84, 0.88, 0.93);
          float line = in.distance / max(fwidth(in.distance), 1e-8);
          color *= mix(0.32, 1.0, smoothstep(0.4, 1.6, line));
      }
      return float4(color, opacity);
  }

  struct Backdrop { float4 position [[position]]; float2 uv; };
  vertex Backdrop backgroundVertex(uint id [[vertex_id]]) {
      float2 uv = float2(id == 1 ? 3 : -1, id == 2 ? 3 : -1);
      return {float4(uv, 1, 1), uv};
  }

  fragment float4 backgroundFragment(Backdrop in [[stage_in]], constant View &view [[buffer(1)]]) {
      float dark = view.options.y;
      float glow = saturate(1.0 - length(in.uv - float2(0,0.28)) * 0.68);
      float3 color = mix(float3(0.90,0.924,0.95), float3(0.085,0.101,0.136), dark) + glow * 0.065;
      if (view.options.w > 0) {
          // Intersect the camera ray with the model's XY plane. Fade near the horizon.
          float2 xy = in.uv / view.scale;
          float3 origin = float3(xy, 0) * view.basis;
          float3 ray = float3(-xy * view.options.x, 1) * view.basis;
          float z = -view.centerRadius.z / view.centerRadius.w;
          float depth = (z - origin.z) / (abs(ray.z) < 0.001 ? 0.001 : ray.z);
          float2 plane = (origin + depth * ray).xy;
          float step = pow(10.0, floor(log10(view.centerRadius.w / max(view.scale.x, view.scale.y) * 0.6)));
          float2 cell = (plane * view.centerRadius.w + view.centerRadius.xy) / step;
          float2 pixel = max(fwidth(cell), 0.0001);
          float2 dist = abs(fract(cell + 0.5) - 0.5) / pixel;
          float line = 1.0 - smoothstep(0.0, 1.25, min(dist.x, dist.y));
          float fade = smoothstep(0.02, 0.3, abs(ray.z)) * (1.0 - smoothstep(0.12, 0.5, max(pixel.x, pixel.y)));
          fade *= 1.0 - smoothstep(0.0, 1.5, length(in.uv));
          if (depth * view.options.x < 1.0) color += view.options.w * line * fade * mix(-0.13, 0.17, dark);
      }
      return float4(color,1);
  }
  """
