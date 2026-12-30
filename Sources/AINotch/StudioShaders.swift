/// The studio's drawing code, in Metal's language. It is compiled when the app runs, on a background queue, long before
/// the notch first opens (this Mac has no Metal compiler, and the app ships none).
///
/// Every shader is a plain function of points, a few numbers and a list of lights. Space: points, origin at the top
/// middle of the screen, y down. Colour: linear light, encoded at the end and dithered. Only StudioRenderer reads this;
/// the layouts of `Com`, `Draw`, `Crew` and `Prop` are its StudioFrame, StudioDraw, StudioCrew and StudioProp.
enum StudioShaders {
    static let source = common + room + bench + crew + prop

    static let common = """
    #include <metal_stdlib>
    using namespace metal;

    struct Com {
      float4 org;        // the origin (points), pixels per point, how far open (0 closed .. 1 open)
      float4 view;       // the picture's size in pixels, and where it starts when it is a part of the whole
      float4 panel;      // middle x, width, height, corner radius
      float4 misc;       // the small curve at the screen's top edge, lights in use, half the rail, how lit the room is
      float4 cam;        // x scale, scale, y on screen, y in the room
      float4 amb; float4 winC;
      float4 rail;       // the part that is left, lit, warm (0) .. low (1), y
      float4 skyA, skyB, sea, orb, orbC;      // sea.w: stars
      float4 beam;       // angle, strength, glare
      float4 beamC;
      float4 boat;       // where (0..1), there, trouble, the rail in five parts
      float4 face;       // how tall the bench's front is
      float4 L[14];      // lights: x, y, reach, kind (0 lamp with a shade, 1 lantern)
      float4 LC[14];
      float4 S[8];       // lamps: x on screen, how far it hangs (0..1), lit, there
      float4 Sh[9];      // who stands where, for the shadow under them
    };
    struct Draw {
      float4 rect;
      float4 rev;        // the light that opens the room: where it stands and how far it has come
      float4 clip;       // x 1: only inside the notch's shape
    };
    struct VO { float4 pos [[position]]; };

    vertex VO studioVertex(uint id [[vertex_id]], constant Com &C [[buffer(0)]], constant Draw &D [[buffer(1)]]) {
      float2 a = float2(id & 1, id >> 1);
      float2 p = (D.rect.xy + a * D.rect.zw + C.org.xy) * C.org.z;
      p -= C.view.zw;
      VO o; o.pos = float4(p.x / C.view.x * 2. - 1., 1. - p.y / C.view.y * 2., 0., 1.);
      return o;
    }

    static inline float2 PT(constant Com &C, float2 f) { return f / C.org.z - C.org.xy; }
    static inline float sq(float x) { return x * x; }
    static inline float cov(constant Com &C, float d) { return clamp(.5 - d * C.org.z, 0., 1.); }
    static inline float soft(float d, float w) { return clamp(.5 - d / w, 0., 1.); }
    static inline float sdRB(float2 p, float2 b, float r) { r = min(r, min(b.x, b.y)); float2 q = abs(p) - b + r; return min(max(q.x, q.y), 0.) + length(max(q, 0.)) - r; }
    static inline float sdCap(float2 p, float2 a, float2 b, float r) { float2 pa = p - a, ba = b - a; float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-5), 0., 1.); return length(pa - ba * h) - r; }
    static inline float sdEl(float2 p, float2 r) { float k0 = length(p / r), k1 = length(p / (r * r)); return k0 * (k0 - 1.) / max(k1, 1e-4); }
    static inline float smin(float a, float b, float k) { float h = max(k - abs(a - b), 0.) / k; return min(a, b) - h * h * k * .25; }
    static inline float2x2 rot(float a) { float c = cos(a), s = sin(a); return float2x2(float2(c, -s), float2(s, c)); }
    static inline float grain8(float2 f) { return fract(52.9829189 * fract(dot(f, float2(.06711056, .00583715)))); }
    static float panelD(constant Com &C, float2 P) {
      float r = C.panel.w; float2 b = float2(C.panel.y * .5, (C.panel.z + 120.) * .5), q = abs(float2(P.x - C.panel.x, P.y - (C.panel.z - 120.) * .5)) - b + r;
      float2 m = max(q, 0.); float l = pow(pow(m.x, 2.5) + pow(m.y, 2.5), .4);
      float d = min(max(q.x, q.y), 0.) + l - r;
      float fl = C.misc.x;
      if (fl > .1) { float2 c = float2(abs(P.x - C.panel.x) - C.panel.y * .5, P.y); if (c.x > -1. && c.x < fl && c.y < fl) d = min(d, fl - length(float2(fl) - c)); }
      return d;
    }
    static inline float mask(constant Com &C, constant Draw &D, float2 P) {
      return (D.clip.x > .5 ? cov(C, panelD(C, P)) : 1.) * (1. - smoothstep(.60, 1.35, length((P - D.rev.xy) / D.rev.zw)));
    }
    static inline float3 enc(float3 c, float2 f) {
      c = max(c, 0.); float3 k = max(c - .55, 0.); c = min(c, .55) + .45 * (1. - exp(-k / .45));
      c = pow(c, float3(1. / 2.2));
      return c + (grain8(f) - .5) / 255.;
    }
    // Light that falls on an upright plane at P.
    static float3 irr(constant Com &C, float2 P) {
      float3 s = float3(0.); int n = int(C.misc.y);
      for (int i = 0; i < n; i++) {
        float2 v = P - C.L[i].xy; float d = length(v), R = C.L[i].z;
        float a = 1. / (1. + 4. * d * d / (R * R));
        if (C.L[i].w < .5) { float c = v.y / (d + .001); a *= smoothstep(.30, .86, c); }
        s += C.LC[i].rgb * a;
      }
      return s;
    }
    static inline void over(thread float4 &c, float3 k, float a) { c = float4(mix(c.rgb, k, a / max(a + c.a * (1. - a), 1e-4)), a + c.a * (1. - a)); }

    """

    // MARK: the wall, the rail, the lamps, the window

    private static let room = """
    static inline float hash21(float2 p) { return fract(sin(dot(p, float2(41.3, 289.1))) * 43758.5453); }
    constant float2 stars7[7] = { float2(-52., 63.), float2(-38., 74.), float2(-23., 62.), float2(-8., 70.), float2(8., 61.), float2(49., 66.), float2(57., 79.) };

    // What is outside, w in the room's points.
    static float3 outside(constant Com &C, float2 w) {
      float hz = 113., z = C.cam.y;
      float t = clamp((w.y - 56.) / (hz - 56.), 0., 1.);
      float3 c = mix(C.skyA.rgb, C.skyB.rgb, pow(t, 1.6));
      float od = length(w - C.orb.xy);
      c += C.orbC.rgb * (cov(C, (od - C.orb.z) * z) + .22 * exp(-od * od / 260.)) * C.orb.w;
      for (int i = 0; i < 7; i++) { float d = length(w - stars7[i]); c += float3(.75, .85, 1.) * C.sea.w * (.5 + .5 * hash21(stars7[i])) * exp(-d * d / .32); }
      // The light on its rock.
      float2 L = float2(30., 81.); float2 v = w - L;
      float a = C.beam.x, cs = cos(a);
      for (int k = 0; k < 2; k++) {
        float dir = k == 0 ? 1. : -1., x = v.x * sign(cs) * dir, hw = 1.1 + max(x, 0.) * .17;
        float b = smoothstep(0., 2., x) * (1. - smoothstep(hw * .25, hw, abs(v.y))) * exp(-max(x, 0.) / (18. + 70. * abs(cs))) * abs(cs);
        c += C.beamC.rgb * b * C.beam.y * (k == 0 ? .62 : .34);
      }
      // Sea.
      if (w.y > hz) {
        float dy = w.y - hz; c = mix(C.sea.rgb * 1.35, C.sea.rgb * .7, clamp(dy / 17., 0., 1.));
        float g = exp(-sq((w.x - L.x) / (3. + dy * .7))); c += C.beamC.rgb * g * .10 * C.beam.y * (.6 + .4 * sin(dy * 2.6)) * (1. + 3. * C.beam.z);
        float go = exp(-sq((w.x - C.orb.x) / (2.5 + dy * .6))); c += C.orbC.rgb * go * .10 * C.orb.w * (.6 + .4 * sin(dy * 2.9 + 1.));
      }
      c = mix(c, float3(.004, .006, .009), cov(C, sdEl(w - float2(31., 114.6), float2(16., 3.6)) * z));
      float ty = (w.y - 86.) / (113. - 86.), tw = mix(2.6, 4.4, clamp(ty, 0., 1.));
      float tower = max(abs(w.x - L.x) - tw, max(86. - w.y, w.y - 114.));
      float3 tc = mix(float3(.20, .21, .22), float3(.055, .065, .08), smoothstep(-tw, tw, w.x - L.x));
      tc = mix(tc, tc * .30, step(.36, ty) * step(ty, .62));
      tc += C.beamC.rgb * .10 * C.beam.y * exp(-(w.y - 84.) / 9.);
      c = mix(c, tc, cov(C, tower * z));
      c = mix(c, float3(.01), cov(C, sdRB(w - float2(30., 86.2), float2(4.3, .75), .3) * z));
      c = mix(c, float3(.012), cov(C, max(abs(w.x - 30.) - (w.y - 73.6) * .95, max(73.6 - w.y, w.y - 77.2)) * z));
      float lampd = length(v / float2(1., 1.15));
      c += C.beamC.rgb * (1.5 * (1. - smoothstep(1.7, 2.7, lampd)) + C.beam.y * .55 * exp(-lampd * lampd / 22.) + C.beam.z * .9 * exp(-lampd / 9.));
      // A release on its way: a small boat that comes in under the light.
      if (C.boat.y > .01) {
        float2 b = w - float2(mix(-74., 15., C.boat.x), 114.2);
        float hull = max(max(abs(b.x) - (5.2 - b.y * 1.1), b.y - 1.5), -b.y - 1.1);
        float cab = sdRB(b - float2(-1.2, -2.4), float2(1.7, 1.5), .4);
        c = mix(c, float3(.02, .024, .03), cov(C, min(hull, cab) * z) * C.boat.y);
        float3 lc = mix(float3(1., .80, .50), float3(1., .16, .10), C.boat.z); float ld = length(b - float2(2.1, -3.3));
        c = mix(c, float3(.02), cov(C, sdCap(b, float2(2.1, -1.), float2(2.1, -3.), .28) * z) * C.boat.y);
        c += lc * C.boat.y * (1.4 * (1. - smoothstep(.4, 1.1, ld)) + .45 * exp(-ld * ld / 9.) + .25 * step(0., b.y - 1.2) * exp(-b.x * b.x / 8.) * exp(-(b.y - 1.2) / 3.));
      }
      return c;
    }

    fragment float4 studioRoom(VO in [[stage_in]], constant Com &C [[buffer(0)]], constant Draw &D [[buffer(1)]]) {
      float2 F = in.pos.xy + C.view.zw, P = PT(C, F);
      float M = mask(C, D, P); if (M <= 0.) discard_fragment();
      float z = C.cam.y, lit = C.misc.w, uHalf = C.misc.z;
      float2 w = float2(P.x / C.cam.x, (P.y - C.cam.z) / z + C.cam.w);
      float3 I = irr(C, P);
      float3 alb = float3(.150, .134, .130);
      float boards = smoothstep(.0, .9, abs(fract(w.x / 28. + .5) - .5) * 28.);
      alb *= mix(.86, 1., boards);
      float3 c = alb * (C.amb.rgb * float3(.44, 1.02, 2.30) * (1.55 - .55 * abs(P.x) / (C.panel.y * .5)) + I * .95);   // night in the corners, lamp light in the pools
      c += alb * C.winC.rgb * .55 * exp(-sq(length((w - float2(0., 93.)) / float2(150., 82.)))) * lit;
      // The crew's soft shadow on the wall.
      for (int i = 0; i < 8; i++) { if (C.S[i].w < .01) continue; float2 q = (P - float2(C.S[i].x, C.cam.z + z * (160. - C.cam.w))) / z * float2(1., .9); c *= 1. - .5 * C.S[i].w * exp(-dot(q, q) / 620.); }
      c *= smoothstep(26., 74., w.y) * lit;
      // The window.
      float wd = sdRB(w - float2(0., 93.), float2(66., 39.), 6.);
      float inn = sdRB(w - float2(0., 93.), float2(62.5, 35.5), 3.5);
      float3 frame = float3(.060, .052, .046) * (C.amb.rgb * 2. + I * .8 + C.winC.rgb * .45) + float3(.0025);
      frame += C.winC.rgb * .05 * (1. - smoothstep(0., 3.2, inn));
      c = mix(c, frame * lit, cov(C, wd * z));
      if (inn * z < 1.) {
        float3 vw = outside(C, w) * lit;
        float mull = abs(w.x) - 1.1;
        vw *= mix(.78, 1., smoothstep(0., 5., -inn));
        vw = mix(vw, frame * lit * .8, cov(C, mull * z));
        c = mix(c, vw, cov(C, inn * z));
      }
      // The sill under it.
      float sill = sdRB(w - float2(0., 133.6), float2(70., 1.9), 1.);
      c = mix(c, (float3(.10, .085, .07) * (C.amb.rgb * 2. + I) + C.winC.rgb * .035) * lit, cov(C, sill * z));
      // Light in the air under each lamp, then the lamps.
      for (int i = 0; i < 8; i++) {
        if (C.S[i].w < .01) continue;
        float2 L = C.L[i].xy; float2 v = (P - L) / z; float d = length(v); float3 lc = C.LC[i].rgb;
        float cone = smoothstep(.56, .90, v.y / (d + .001)) * exp(-max(v.y, 0.) / 52.) * smoothstep(-1., 3., v.y);
        c += lc * cone * .042;
        float cab = max(abs(v.x) - .45, max(-(L.y - C.rail.w) / z - v.y, v.y + 9.));
        c = mix(c, float3(.018, .016, .015) + I * .01, cov(C, cab * z) * C.S[i].w);
        float2 q = v - float2(0., -1.2);
        float dome = max(sdEl(q - float2(0., .6), float2(12.5, 10.5)), q.y - .6); dome = min(dome, sdRB(q - float2(0., -9.6), float2(2.3, 1.9), .8));
        float side = q.x / 12.5;
        float3 sh = float3(.055, .060, .064) * (C.amb.rgb * 2.2 + .05) + float3(.030) * exp(-sq((side + .38) / .22)) * (.35 + .65 * C.S[i].z);
        sh += lc * .05 * smoothstep(-3., .6, q.y);
        c = mix(c, sh * lit, cov(C, dome * z) * C.S[i].w);
        float mouth = sdEl(q - float2(0., 1.1), float2(10.4, 1.35));
        c = mix(c, mix(float3(.012), lc * 1.15, min(1., C.S[i].z * 1.2)), cov(C, mouth * z) * C.S[i].w);
        float2 g = (v - float2(0., 1.)) / float2(11., 4.5);
        c += lc * .16 * exp(-dot(g, g)) * C.S[i].w;
      }
      // The rail: a glass tube. The part that is still lit is what is left of the week.
      float ry = (P.y - C.rail.w) / z, rx = w.x;
      float rail = sdRB(float2(rx, ry), float2(uHalf + 2., 1.9), 1.9);
      float end = mix(-uHalf, uHalf, C.rail.x);
      float3 lc = mix(float3(1., .83, .58), float3(1., .46, .10), smoothstep(0., .6, C.rail.z)); lc = mix(lc, float3(1., .14, .08), smoothstep(.6, 1., C.rail.z));
      float seg = C.boat.w > .5 ? smoothstep(.8, 2., abs(fract((rx + uHalf) / (2. * uHalf) * 5. + .5) - .5) * (2. * uHalf / 5.)) : 1.; rail = mix(4., rail, step(.5, seg));
      float on = (1. - smoothstep(-.8, .8, rx - end)) * seg;
      float3 glass = float3(.020, .023, .026) + float3(.045) * (1. - smoothstep(-1.5, -.4, ry)) * C.amb.rgb * 8.;
      c = mix(c, (glass + I * .02) * lit, cov(C, rail * z));
      c += lc * C.rail.y * lit * on * .85 * cov(C, (rail + .7) * z);
      float rd = length(float2(rx - clamp(rx, -uHalf + 2., max(end - 2., -uHalf + 2.)), ry)); c += lc * C.rail.y * lit * .085 * exp(-rd * rd / 30.);
      c += lc * C.rail.y * lit * .5 * exp(-sq((rx - end) / 2.2) - ry * ry / 3.);
      return float4(enc(c, F), 1.) * M;
    }

    """

    // MARK: the bench, the floor, and what the lamps and the window lay on them

    private static let bench = """
    fragment float4 studioBench(VO in [[stage_in]], constant Com &C [[buffer(0)]], constant Draw &D [[buffer(1)]]) {
      float2 F = in.pos.xy + C.view.zw, P = PT(C, F); float z = C.cam.y;
      float2 w = float2(P.x / C.cam.x, (P.y - C.cam.z) / z + C.cam.w);
      float M = mask(C, D, P); if (w.y < 163. || M <= 0.) discard_fragment();
      float top = 174., face = C.face.x;
      float3 wood = float3(.150, .098, .066);
      float grain = .5 + .5 * sin(w.y * 2.1 + sin(w.x * .021) * 2.4 + sin(w.x * .13) * .35);
      float3 pool = float3(0.); int n = int(C.misc.y);
      for (int i = 0; i < n; i++) { float dx = (P.x - C.L[i].x) / z; if (C.L[i].w < .5) pool += C.LC[i].rgb * (.95 * exp(-dx * dx / 560.) + .16 * exp(-dx * dx / 3600.)); else pool += C.LC[i].rgb * .12 * exp(-dx * dx / 9000.); }
      float3 c;
      if (w.y < top) {
        float t = (w.y - 164.) / 10.;
        c = wood * (1.05 - .10 * grain) * (C.amb.rgb * 1.8 + pool * (.62 + .38 * t) + C.winC.rgb * .55 * exp(-w.x * w.x / 6400.));
        c += pool * .020 * t * t * t;
        for (int i = 0; i < 9; i++) { float2 q = float2((P.x - C.Sh[i].x) / z / 19., (w.y - 169.6) / 4.6); c *= 1. - .62 * C.Sh[i].y * exp(-dot(q, q) * 1.7); }
      } else if (w.y < top + face) {
        float t = (w.y - top) / face;
        c = wood * .52 * (C.amb.rgb * 1.2 + pool * .30 * exp(-t * 2.4) + C.winC.rgb * .05 * exp(-w.x * w.x / 5200.));
        c += wood * pool * .55 * (1. - smoothstep(0., 1.4, w.y - top));
        c *= 1. - .35 * smoothstep(.8, 1., t);
      } else {
        float y = w.y - top - face;
        float3 fl = float3(.060, .058, .060);
        c = fl * (C.amb.rgb * float3(.55, 1.05, 2.0) * 1.5);
        c += fl * irr(C, P) * .55;
        // The lamps in the polished floor.
        for (int i = 0; i < 8; i++) { float dx = (P.x - C.L[i].x) / z; c += C.LC[i].rgb * .0075 * exp(-dx * dx / 210.) * exp(-y / 26.) * smoothstep(0., 6., y); }
        c *= smoothstep(-6., 12., y) * .6 + .4;
      }
      c *= 1. - .35 * smoothstep(.74, 1.01, abs(P.x) / (C.panel.y * .5));
      return float4(enc(c * C.misc.w, F), 1.) * M * cov(C, (164. - w.y) * z);
    }

    """

    // MARK: one of the crew

    static let crew = """
    struct Crew {
      float4 c0;         // x, y, points per unit, lean
      float4 c1;         // half width, half height, top radius, foot radius
      float4 c2;         // taper, ears, droop, middle's offset
      float4 c3;         // eyes: y, half distance, shut (0..1), curve of the shut line (-1 asleep .. 1 happy)
      float4 c4;         // look x, look y, pupil, brow
      float4 c5;         // mouth: round, smile, flat
      float4 c6;         // stretch x, stretch y, light on it, own light from below
      float4 paw;        // left x y, right x y, in units
      float4 tool;       // which, there, a, b
      float4 body, shade, glow, amb;
      float4 arm;        // left, right
    };
    static float ears(constant Crew &W, float2 q) {
      int e = int(W.c2.y + .5); float dr = W.c2.z; float2 m = float2(abs(q.x), q.y); float top = -W.c1.y;
      float2 sag = float2(1.5, 1.0) * dr;
      if (e == 0) return sdCap(m, float2(3.5, top + 2.4), float2(3.5, top - .35) + sag, 1.3);
      if (e == 1) return sdCap(m, float2(2.5, top + 1.6), float2(2.9, top - 3.4) + sag * 1.5, 1.12);
      if (e == 2) return length(m - float2(4.7, top + .95) - sag * .5) - 2.15;
      if (e == 3) return min(sdCap(q, float2(0., top + .6), float2(.55 + dr * 1.6, top - 2.1 + dr * 1.4), .42), length(q - float2(.7 + dr * 2., top - 3. + dr * 2.)) - 1.15);
      if (e == 4) { float2 a = m - float2(4.05, top + 1.5); float2 ap = float2(.9, -3.9) + sag; float k = clamp(dot(a, ap) / dot(ap, ap), 0., 1.); return (length(a - ap * k) - mix(2.15, .50, k)) * .93; }
      if (e == 5) return sdRB(m - float2(4.2, top - .25) - sag * .5, float2(1.45, 1.75), .55);
      if (e == 6) return min(sdCap(q, float2(-.2, top + .4), float2(-1.7 - dr, top - 1.9 + dr * 1.5), .62), sdCap(q, float2(.3, top + .4), float2(1.5 + dr, top - 2.5 + dr * 1.8), .62));
      if (e == 7) return sdCap(m, float2(W.c1.x - 2.6, top + 1.9), float2(W.c1.x + 1.0, top + 5.4) + sag * .4, 1.45);
      return length((q - float2(0., top - .55 + dr * .5)) / float2(1., .92)) - 1.75;
    }
    static float bodyK(constant Crew &W, float2 q, float k) {
      float t = clamp((q.y + W.c1.y) / (2. * W.c1.y), 0., 1.);
      float2 s = float2(q.x / mix(1. - W.c2.x, 1., t), q.y);
      float r = mix(W.c1.z, W.c1.w, smoothstep(-.6, .6, q.y));
      return smin(sdRB(s, W.c1.xy, r), ears(W, q), k);
    }
    static float3 lightOn(constant Com &C, constant Crew &W, float2 P, float3 N, float u) {
      float3 s = W.amb.rgb * (1.7 - .5 * N.y); int n = int(C.misc.y);
      for (int i = 0; i < n; i++) {
        float2 v = C.L[i].xy - P; float d = length(v), R = C.L[i].z; float a = 1. / (1. + 2.2 * d * d / (R * R)); bool lamp = C.L[i].w < .5; float3 k = C.LC[i].rgb;
        if (lamp) { float c = -v.y / (d + .001); a *= smoothstep(.30, .80, c); }
        float3 L = normalize(float3(v, lamp ? 20. : 26. * u * .33));
        float3 lc = mix(k, float3(dot(k, float3(.34, .5, .16))), lamp ? .50 : (k.g < k.r * .3 ? .86 : .72)); s += lc * a * (max(dot(N, L), 0.) * .95 + .10);
      }
      float2 vw = float2(0., 93.) - P; s += C.winC.rgb * .10 * max(dot(N, normalize(float3(vw, -8.))), 0.) * exp(-length(vw) / 220.) * 1.6;
      return s;
    }
    // Arms: round, a little thicker at the paw.
    static void arm(constant Com &C, constant Crew &W, int i, thread float4 &c, float2 q, float2 P, float u) {
      float2 sL = float2(-W.c1.x + .1, W.c2.w + 3.2), sR = float2(W.c1.x - .1, W.c2.w + 3.2);
      float bg = smoothstep(2.6, 4.2, u) * float(i); sR += bg * float2(-2.6, .5); float2 a0 = i == 0 ? sL : sR, b0 = i == 0 ? W.paw.xy : W.paw.zw; float2 ba = b0 - a0;
      float h = clamp(dot(q - a0, ba) / max(dot(ba, ba), 1e-4), 0., 1.); float2 v = q - a0 - ba * h; float rr = mix(1.22, 1.5 + .36 * bg, h), l = length(v), d = l - rr, there = i == 0 ? W.arm.x : W.arm.y;
      if (d * u < 1. && there > .01) {
        float z = clamp(l / rr, 0., 1.); float3 N = normalize(float3(v / max(l, 1e-3) * z * z, 1.05 - .75 * z));
        float3 al = mix(W.shade.rgb, W.body.rgb, .22 + .20 * h + bg * (.50 - .10 * h)) * (lightOn(C, W, P, N, u) * W.c6.z + W.glow.rgb * W.c6.w * .3); al *= mix(mix(.80, 1., bg), 1., smoothstep(0., .35, h));
        over(c, al, cov(C, d * u) * there * mix(1., smoothstep(.12, .55, h), bg));
      }
    }

    fragment float4 studioCrewBody(VO in [[stage_in]], constant Com &C [[buffer(0)]], constant Draw &D [[buffer(1)]], constant Crew &W [[buffer(2)]]) {
      float2 F = in.pos.xy + C.view.zw, P = PT(C, F); float u = W.c0.z; float2 g = (P - W.c0.xy) / u;
      float M = mask(C, D, P); if (M <= 0.) discard_fragment();
      float4 c = float4(0.);
      float ft = W.c1.y;                                // turns and stretches about its feet
      float2 q = g; q.y -= ft; q = rot(W.c0.w) * q; q /= W.c6.xy; q.y += ft; q.y -= W.c2.w;
      int kind = int(W.c2.y + .5);
      float d = bodyK(W, q, kind == 3 || kind == 6 ? .5 : 1.2);
      if (d * u > 1.) discard_fragment();
      float e = .75; float2 n2 = float2(bodyK(W, q + float2(e, 0.), 2.6) - bodyK(W, q - float2(e, 0.), 2.6), bodyK(W, q + float2(0., e), 2.6) - bodyK(W, q - float2(0., e), 2.6));
      n2 /= max(length(n2), .9);
      float ed = smoothstep(-3.6, .1, d); ed *= ed;
      float3 N = normalize(float3(n2 * ed * 1.25, 1.05 - ed * .8));
      float3 body = W.body.rgb, shade = W.shade.rgb;
      float3 alb = mix(body, shade, .42 * smoothstep(W.c1.y - 3.1, W.c1.y - 2.7, q.y));
      float3 li = lightOn(C, W, P, N, u);
      float3 k = alb * li;
      // Light from its own work: a screen, a phone.
      k += alb * W.glow.rgb * W.c6.w * smoothstep(-5.5, 4., q.y) * (.35 + .65 * N.z);
      // The bright stroke on its brow, as the mascot has it.
      float hl = sdRB(q - float2(-W.c1.x + 4.3, -W.c1.y + 1.25), float2(min(2.6, W.c1.x * .38), .5), .5);
      k += mix(body, float3(1.), .30) * li * .30 * cov(C, hl * u) * step(W.c1.z, 6.2);
      float rim = smoothstep(-.75, -.05, d) * max(-n2.y, 0.); k += mix(body, float3(1.), .25) * li * rim * .55;
      k *= W.c6.z;
      over(c, k, cov(C, d * u));
      // Face.
      float shut = W.c3.z; float3 fl = max(lightOn(C, W, P, float3(0., -.1, 1.), u), 0.) * W.c6.z; float fb = clamp(dot(fl, float3(.33)), .10, 1.15);
      float3 fw = mix(float3(fb), fl, .6), ink = float3(.010, .007, .007);
      float3 lid = body * lightOn(C, W, P, normalize(float3(0., -.1, .97)), u) * .92 * W.c6.z;
      for (int i = 0; i < 2; i++) {
        float s = i == 0 ? -1. : 1.; float2 ec = float2(s * W.c3.y, W.c3.x); float2 r = float2(2.0, 1.86); r *= mix(1., 1.18, 1. - smoothstep(.6, 1., W.c4.z));
        r.y *= max(1. - shut, .04);
        float w = sdEl(q - ec, r), vis = 1. - smoothstep(.72, .92, shut);
        float ew = cov(C, w * u) * vis;
        over(c, float3(.93, .90, .85) * fw, ew);
        float2 pc = ec + float2(W.c4.x * .92, W.c4.y * .78 * (1. - shut * .6));
        float pd = length(q - pc) - 1.08 * W.c4.z;
        over(c, ink, cov(C, pd * u) * ew);
        over(c, float3(.95) * fw, cov(C, (length(q - pc + float2(.30, .38)) - .36) * u) * ew);
        // Upper lid: looking down closes it a little.
        float lidy = ec.y - r.y + max(W.c4.y, 0.) * .80 - .10;
        over(c, lid, cov(C, (q.y - lidy) * u) * ew);
        // Shut: one line, sagging asleep, rising when it is glad.
        float2 l = q - ec - float2(0., .25); float yy = W.c3.w * (l.x * l.x / 3.4 - .75) * .95;
        float ln = max(abs(l.y - yy) - .42, abs(l.x) - 1.75);
        over(c, mix(ink, shade * .12, .3), soft(ln * u * C.org.z, 1.2) * (1. - vis) * .95);
        // Brow.
        if (W.c4.w < .99) { float2 b = rot(s * (W.c4.w - 1.) * .36) * (q - ec - float2(0., -2.55)); over(c, shade * fl * .9, cov(C, sdRB(b, float2(2., .48), .48) * u) * (1. - W.c4.w)); }
      }
      float2 mq = q - float2(0., W.c3.x + 3.55);
      over(c, ink, cov(C, sdEl(mq, float2(.95, .85) * max(W.c5.x, .01)) * u) * step(.05, W.c5.x));
      float sy = mq.y - (.55 - mq.x * mq.x * .24); over(c, ink, soft(max(abs(sy) - .36, abs(mq.x) - 1.75) * u * C.org.z, 1.2) * W.c5.y);
      over(c, shade * .22, cov(C, sdRB(mq, float2(1.05, .36), .36) * u) * W.c5.z);
      return float4(enc(c.rgb, F), 1.) * c.a * M;
    }

    // Arms, and what it works with.
    fragment float4 studioCrewArms(VO in [[stage_in]], constant Com &C [[buffer(0)]], constant Draw &D [[buffer(1)]], constant Crew &W [[buffer(2)]]) {
      float2 F = in.pos.xy + C.view.zw, P = PT(C, F); float u = W.c0.z; float2 q = (P - W.c0.xy) / u;
      float M = mask(C, D, P); if (M <= 0.) discard_fragment();
      float4 c = float4(0.);
      float3 fl = lightOn(C, W, P, float3(0., -.35, .94), u); int t = int(W.tool.x + .5); float k = W.tool.y;
      if (t == 3) arm(C, W, 1, c, q, P, u);              // the paw behind the tubes
      float by = 6.4;                                    // where things stand on the bench
      float3 paper = float3(.50, .43, .33) * fl, body = W.body.rgb;
      if (k > .01 && t == 1) {                           // reading: a book, a page goes over
        float2 b = (q - float2(0., by - 1.75)) / k; float3 cl = (body.r > body.b ? float3(.045, .105, .150) : float3(.270, .090, .060)) * (fl * 1.15 + .02);
        float f = W.tool.z; if (f > .001 && f < .999) { float2 tip = float2(cos(f * 3.14159) * 2.5, -1.75 - sin(f * 3.14159) * 1.5); over(c, paper * 1.1, cov(C, sdCap(b, float2(0., -1.5), tip, .17) * u)); }
        for (int i = 0; i < 2; i++) {
          float s = i == 0 ? -1. : 1.; float2 r = b * float2(s, 1.); r.y += r.x * .15 - .20;
          over(c, paper, cov(C, sdRB(r - float2(1.48, -.32), float2(1.42, 1.62), .2) * u));      // the pages' upper edge
          float pg = sdRB(r - float2(1.62, .12), float2(1.62, 1.72), .32); over(c, cl * (i == 0 ? .86 : 1.) * (1. + .22 * (1. - smoothstep(-1.7, -1.2, r.y - .12))), cov(C, pg * u));
        }
        over(c, cl * .55, cov(C, sdRB(b - float2(0., -.02), float2(.30, 1.70), .2) * u)); over(c, float3(.55, .42, .22) * fl, cov(C, sdRB(b - float2(1.7, -.35), float2(.62, .15), .1) * u) * .8);
      }
      if (k > .01 && t == 2) {                           // writing code: a screen lights its face
        float2 b = q - float2(0., by - 2.5 * k); float d = sdRB(b, float2(4.7, 2.65 * k), .6);
        over(c, float3(.060, .066, .072) * (fl * 1.6 + .25) + W.glow.rgb * .03, cov(C, d * u));
        over(c, float3(.16, .17, .18) * (fl + .12), cov(C, max(d, -(d + .22)) * u) * step(b.y, -1.2));
        over(c, float3(.45) * (fl + .1), cov(C, (length(b) - .42) * u) * .6);
        over(c, float3(.10, .105, .11) * (fl * 1.5 + .1), cov(C, sdRB(q - float2(0., by + .35), float2(5.4, .34), .3) * u));
      }
      if (k > .01 && t == 3) {                           // tests: a rack of tubes that light up one by one
        float2 b = q - float2(W.c1.x > 1. ? 4.9 : 0., by);
        for (int i = 0; i < 4; i++) {
          float2 r = b - float2(-3.6 + 2.4 * float(i), -2.35 * k); float d = sdRB(r, float2(.78, 2.3 * k), .78); float f = clamp(W.tool.z - float(i), 0., 1.);
          bool bad = W.tool.w > .5 && i == 2; float3 lq = bad ? float3(1., .13, .08) : float3(.24, .86, .46);
          over(c, float3(.10, .115, .12) * (fl + .12), cov(C, d * u));
          over(c, lq * (.50 + .35 * (1. - smoothstep(-1.5, 1.5, r.y))) * (bad ? 1.2 : .80), cov(C, max(d + .22, (2.3 - 4.4 * f) * k - r.y) * u) * step(.01, f));
          over(c, float3(.5) * (fl + .1), cov(C, sdRB(r - float2(-.36, -.4), float2(.10, 1.2), .1) * u) * .35);
        }
        over(c, float3(.13, .085, .058) * (fl + .03), cov(C, sdRB(b - float2(0., -.15), float2(5.3, .75), .4) * u));
      }
      if (k > .01 && t == 4) {                           // building: blocks, and a hammer
        float2 b = q - float2(-1.5, by); float hit = W.tool.w * .22;
        float3 bl = float3(.40, .30, .20) * fl;
        over(c, bl, cov(C, sdRB(b - float2(-2.05, -1.3), float2(1.85, 1.35), .4) * u)); over(c, bl * .86, cov(C, sdRB(b - float2(2.05, -1.3), float2(1.85, 1.35), .4) * u));
        float up = W.tool.z; over(c, bl * 1.12, cov(C, sdRB(b - float2(0., -4.1 + hit - 6. * (1. - up) * (1. - up)), float2(1.85, 1.35), .4) * u) * smoothstep(0., .25, up) * k);
        float2 h = W.paw.zw; float an = mix(-.55, 1.25, W.tool.w); float2 r = rot(-an) * (q - h);
        over(c, float3(.30, .20, .12) * fl, cov(C, sdCap(r, float2(0., .4), float2(0., -4.2), .42) * u) * k); over(c, float3(.34, .36, .38) * fl, cov(C, sdRB(r - float2(-.35, -4.5), float2(1.75, .95), .35) * u) * k);
      }
      if (k > .01 && t == 5) {                           // looking at the app on a phone
        float2 b = rot(.16) * (q - float2(5.1, by - 3.4)); float d = sdRB(b, float2(2.3, 3.9) * k, .75);
        over(c, float3(.035, .038, .042) * (fl + .4), cov(C, d * u)); float sc = sdRB(b, float2(1.92, 3.5) * k, .45);
        float3 s = float3(.10, .17, .20); float y = b.y + 3.5;
        s = mix(s, float3(.42, .52, .52), step(y, 1.35) * .8);
        float yy = fract((y + W.tool.z * 2.1) / 2.1) * 2.1; s = mix(s, float3(.30, .40, .42), cov(C, sdRB(float2(b.x, yy - 1.05), float2(1.5, .72), .3) * u) * step(1.6, y) * .85);
        over(c, s * 1.15, cov(C, sc * u) * k);
      }
      if (k > .01 && t == 6) {                           // helpers: three small ones at its side
        for (int i = 0; i < 3; i++) {
          float ph = W.tool.z * 6.2832 + float(i) * 2.1; float2 b = q - float2(i == 0 ? -10.3 : (i == 1 ? 8.9 : 11.9), by - 1.75 - .34 * max(sin(ph), 0.));
          float d = smin(sdRB(b, float2(1.75, 1.75), 1.2), length(float2(abs(b.x) - .9, b.y + 1.8)) - .42, .4);
          over(c, mix(body, float3(1.), .10) * lightOn(C, W, P, float3(0., -.5, .86), u) * (1. - .25 * smoothstep(0., 2., b.y)), cov(C, d * u) * k);
          over(c, float3(.01), cov(C, (length(float2(abs(b.x) - .72, b.y + .15)) - .32) * u) * k);
        }
      }
      if (k > .01 && t == 8) {                           // the result: a small parcel, tied
        float2 b = q - W.tool.zw; float d = sdRB(b, float2(3.3, 2.3) * k, .5);
        float3 pl = lightOn(C, W, P, float3(0., -.45, .9), u) + .20, box = mix(body, float3(.75, .66, .52), .45) * pl; over(c, box, cov(C, d * u)); over(c, box * 1.25, cov(C, max(d, b.y + 1.6 * k) * u));
        over(c, float3(.10, .60, .30) * (pl * .7 + .35), cov(C, max(d, abs(b.x) - .55) * u));
        over(c, float3(.13, .70, .36) * (pl * .7 + .35), cov(C, sdEl(float2(abs(b.x) - .95, b.y + 2.85 * k), float2(.95, .6)) * u) * k);
      }
      if (t != 3) arm(C, W, 1, c, q, P, u);
      arm(C, W, 0, c, q, P, u);
      return float4(enc(c.rgb, F), 1.) * c.a * M;
    }

    """

    // MARK: things: shadow, lantern, glow, board, counter, parcel, reel, edge light

    static let prop = """
    struct Prop { float4 kind; float4 A; float4 B; float4 col; float4 col2; };

    fragment float4 studioProp(VO in [[stage_in]], constant Com &C [[buffer(0)]], constant Draw &D [[buffer(1)]], constant Prop &U [[buffer(2)]]) {
      float2 F = in.pos.xy + C.view.zw, P = PT(C, F); int kind = int(U.kind.x + .5); float4 A = U.A, B = U.B; float3 col = U.col.rgb, col2 = U.col2.rgb;
      if (kind == 0) {                                   // the open notch's shadow on the screen behind it
        float d = panelD(C, P - float2(0., 8.)); float a = .42 * A.x * exp(-sq(max(d, 0.)) / 420.) + .25 * A.x * exp(-max(d, 0.) / 3.);
        return float4(0., 0., 0., a * (1. - cov(C, panelD(C, P))));
      }
      if (kind == 1) return float4(0., 0., 0., 1.) * cov(C, panelD(C, P));      // the black it is made of
      if (kind == 2) {                                   // a glow: light only, it never darkens
        float2 v = (P - A.xy) / A.zw; float g = max(1. - dot(v, v), 0.); g = g * g * g;
        return float4(max(col * g * B.x + (grain8(F) - .5) / 255. * step(.001, g), 0.), 0.) * mask(C, D, P);
      }
      if (kind == 3) {                                   // the lantern: state you can see from across the room
        float2 q = rot(B.y) * (P - A.xy) - float2(0., A.w); q /= A.z; float4 c = float4(0.); float px = A.z; float3 fr = mix(float3(.040, .034, .030), float3(.20, .165, .14) + col * .10, B.z);   // hangs from A.xy
        over(c, fr, cov(C, (abs(length(q - float2(0., -6.3)) - 2.0) - .32) * px));
        if (col2.z > .01) over(c, fr * .9, cov(C, (abs(q.x) - .42) * px) * step(-8.3 - col2.z, q.y) * step(q.y, -8.1));      // the cord it hangs on
        float gl = sdRB(q, float2(3.5, 4.0), 1.9); float2 f = (q - float2(0., .8)) / float2(2.3, 2.9);
        float3 gc = col * (1. - col2.y) * (mix(.55, .17, col2.x) + mix(1.5, 1.05, col2.x) * exp(-dot(f, f)));
        gc += float3(.012, .013, .016) * col2.y; over(c, gc, cov(C, gl * px));
        over(c, float3(1., .95, .86) * 1.4, cov(C, sdEl(q - float2(0., 1.), float2(.95, 1.75)) * px) * .92 * (1. - col2.y));
        over(c, fr * 1.2, cov(C, sdRB(q - float2(0., -4.3), float2(2.9, .85), .5) * px)); over(c, fr * 1.2, cov(C, sdRB(q - float2(0., 4.3), float2(3.9, .8), .45) * px));
        over(c, fr * 1.2, cov(C, (abs(abs(q.x) - 3.35) - .22) * px) * step(abs(q.y), 4.));
        return float4(enc(c.rgb, F), 1.) * c.a * B.x * mask(C, D, P);
      }
      if (kind == 4) {                                   // the board: slate, still, made to be read
        float2 h = A.zw * .5; float2 q = P - A.xy - h; float d = sdRB(q, h, B.x);
        float3 I = irr(C, P);
        float4 c = float4(0., 0., 0., .55 * exp(-max(sdRB(q - float2(0., 7.), h, B.x), 0.) / 9.));
        float3 k = float3(.0098, .0112, .0125) + float3(.022, .021, .019) * I * .55;
        k *= 1.12 - .20 * (q.y / h.y * .5 + .5);
        over(c, k, cov(C, d));
        float rim = cov(C, d) * (1. - cov(C, d + 1.)); over(c, (float3(.05) + col * .55 * exp(-(P.x - A.x) / 130.)) * (1.1 - .8 * (q.y / h.y * .5 + .5)), rim * .9);
        return float4(enc(c.rgb, F), 1.) * c.a * B.y * mask(C, D, P);
      }
      if (kind == 5) {                                   // the counter: the notch's own lower edge, come down
        float y = P.y - A.x, th = 8. * B.x; if (y < -th) discard_fragment(); float hgt = max(A.y, .01);
        float3 wood = float3(.170, .110, .074); float3 I = irr(C, P);
        float grain = .5 + .5 * sin(P.y * 1.7 + sin(P.x * .017) * 2.7 + sin(P.x * .11) * .4);
        float3 c;
        if (y < 0.) { c = wood * (1.02 - .08 * grain) * (C.amb.rgb * 2.2 + I * .80); float2 q = float2((P.x - A.z) / 38., (y + 3.5) / 5.); c *= 1. - .62 * A.w * exp(-dot(q, q) * 1.6); }
        else { float t = clamp(y / hgt, 0., 1.); c = wood * .50 * (C.amb.rgb * 1.8 + I * .42 * (1. - .5 * t)); c += wood * I * .55 * (1. - smoothstep(0., 1.5, y)); c *= 1. - .28 * t; }
        return float4(enc(c, F), 1.) * B.y * mask(C, D, P) * cov(C, -(y + th));
      }
      if (kind == 6) {                                   // a parcel on the bench; A.w: how much of its paper is its own colour
        float2 q = (P - A.xy) / A.z; float4 c = float4(0.); float px = A.z; float3 I = irr(C, P) + C.amb.rgb * 2. + .16 * B.x + C.winC.rgb * .10;
        float d = sdRB(q - float2(0., -2.3), float2(3.3, 2.3), .5); float3 b = mix(col, float3(.75, .66, .52), .45 * (1. - A.w));
        over(c, b * I, cov(C, d * px)); over(c, b * I * 1.3, cov(C, max(d, q.y + 3.8) * px)); over(c, float3(.10, .60, .30) * (I * .7 + .10), cov(C, max(d, abs(q.x) - .55) * px));
        over(c, float3(.13, .70, .36) * (I * .7 + .10), cov(C, sdEl(float2(abs(q.x) - .95, q.y + 5.15), float2(.95, .6)) * px));
        return float4(enc(c.rgb, F), 1.) * c.a * B.y * mask(C, D, P);
      }
      if (kind == 7) {                                   // a reel that turns: something runs in the background
        float2 q = (P - A.xy) / A.z; float4 c = float4(0.); float px = A.z; float3 I = irr(C, P) + C.amb.rgb * 2.2 + C.winC.rgb * .05;
        over(c, float3(.16, .11, .075) * I, cov(C, sdRB(q - float2(0., -.45), float2(3.6, .55), .4) * px)); over(c, float3(.12, .12, .125) * I, cov(C, sdRB(q - float2(0., -1.6), float2(.6, 1.2), .3) * px));
        float2 r = rot(A.w) * (q - float2(0., -4.4)); float d = length(r) - 3.2; float3 m = float3(.42, .44, .46) * I;
        over(c, m, cov(C, d * px)); over(c, m * .55, cov(C, max(d, -(d + .45)) * px));
        for (int i = 0; i < 3; i++) { float a = float(i) * 2.0944; float2 h = float2(cos(a), sin(a)) * 1.62; over(c, float3(.010, .012, .014) + I * .01, cov(C, (length(r - h) - .85) * px)); }
        over(c, float3(.2) * I, cov(C, (length(r) - .5) * px));
        return float4(enc(c.rgb, F), 1.) * c.a * B.y * mask(C, D, P);
      }
      if (kind == 8) {                                   // the lit edge of the shape: a hairline
        float ln = cov(C, abs(panelD(C, P) + .5) - .5);
        return float4(float3(A.x * ln), A.x * ln);
      }
      if (kind == 9) {                                   // closed: lamplight under the lower edge, like light under a door
        float2 q = P - A.xy; float e = abs(q.x) / A.z, f = exp(-pow(e, 2.6) * 1.15);
        float ln = cov(C, abs(q.y) - A.w) * f * B.x; float up = step(q.y, 0.) * exp(q.y / 2.6) * f * B.x * .20, dn = smoothstep(-.5, .5, q.y - A.w) * exp(-max(q.y - A.w, 0.) / 3.4) * pow(f, 1.5) * B.x * B.y;
        float3 c = mix(col, float3(1., .96, .88), .30 * f) * ln + col * (up + dn); float a = clamp(ln + dn * .85 + up, 0., 1.);
        return float4(max(c + (grain8(F) - .5) / 255. * step(.004, a), 0.), a);
      }
      return float4(0.);
    }

    // A part that was drawn before and has not changed since; D.clip.zw is where it starts, in pixels.
    fragment float4 studioKept(VO in [[stage_in]], constant Draw &D [[buffer(1)]], texture2d<float> kept [[texture(0)]]) {
      return kept.read(uint2(in.pos.xy - D.clip.zw));
    }

    """
}
