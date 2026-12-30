import Foundation

/// Today's picture: the sky over the water, the quay, a house for each agent, a window for each stretch of time, and the
/// lighthouse that is production. The helpers, the crew and the things on the counter are the studio's own.
///
/// `C.rail` holds what all of it shares: x the height where the water begins, y 0 at night and 1 by day.
enum StreetShaders {
    static let source = StudioShaders.common + StudioShaders.crew + StudioShaders.prop + sky + quay + wall + window + misc

    // MARK: sky, water, and the light of the lighthouse on both

    private static let sky = """
    // The past steps back into the night, or the day's haze: the colour of the sky at that height.
    static inline float3 skyAt(constant Com &C, float y) { return mix(C.skyA.rgb, C.skyB.rgb, pow(clamp(y / C.rail.x, 0., 1.), 1.5)); }

    struct Sky { float4 hz; float4 lamp; float4 color; };      // water begins, quay's end, foot, top · x, y, strength, angle of the turn
    fragment float4 streetSky(VO in [[stage_in]], constant Com &C [[buffer(0)]], constant Draw &D [[buffer(1)]], constant Sky &U [[buffer(2)]]) {
      float2 F = in.pos.xy, P = PT(C, F), v = P - U.lamp.xy; float d = length(v), day = C.rail.y; float3 k;
      if (P.y < U.hz.x) {
        float t = clamp((P.y - U.hz.w) / (U.hz.x - U.hz.w), 0., 1.); k = mix(C.skyA.rgb, C.skyB.rgb, pow(t, 1.5));
        float len = abs(cos(U.lamp.w)), ang = abs(v.y) / (abs(v.x) + 7.);
        float beam = exp(-sq(ang / mix(.42, .105, len))) * exp(-abs(v.x) / (210. * len + 14.)) * smoothstep(0., 20., abs(v.x));
        k += U.color.rgb * U.lamp.z * (.20 * exp(-d / 17.) + .045 * exp(-d / 75.) + .17 * beam) * mix(1., .25, day);
      } else {
        float y = P.y - U.hz.x; k = mix(C.skyB.rgb * .62, C.sea.rgb, smoothstep(0., 70., y));
        float n = sin(P.y * 1.55 + sin(P.x * .045 + P.y * .17) * 1.9) + .55 * sin(P.y * .71 + P.x * .052);
        k *= 1. + .10 * n * smoothstep(0., 30., y);
        float w = 8. + y * .085, r = exp(-sq(v.x / w)) * smoothstep(-.25, 1.05, n + .35 * exp(-y / 20.)) * exp(-y / 170.);
        k += U.color.rgb * U.lamp.z * (r * .34 + .022 * exp(-sq(v.x / (w * 4.))) * exp(-y / 120.)) * mix(1., .3, day);
      }
      return float4(enc(k, F), 1.);
    }

    """

    // MARK: the quay in front of the houses, and the light that falls out of their doors

    private static let quay = """
    struct Quay { float4 hz; float4 pool[24]; float4 color[24]; };      // begins, its end, pools · x, half width, strength
    fragment float4 streetQuay(VO in [[stage_in]], constant Com &C [[buffer(0)]], constant Draw &D [[buffer(1)]], constant Quay &U [[buffer(2)]]) {
      float2 F = in.pos.xy, P = PT(C, F); float day = C.rail.y, y = P.y - U.hz.x, row = log(1. + max(y, 0.) / 46.) * 5.2, ln = abs(fract(row) - .5) * 2.;
      float px = .5 / (46. + y) * 5.2; float3 alb = mix(float3(.090, .083, .080), float3(.70, .66, .61), day);
      alb *= mix(.74, 1., smoothstep(1., 1. - px * 3., ln)); alb *= .95 + .05 * sin(floor(row) * 7.3);
      float3 I = mix(float3(.030, .037, .052) * 1.2, float3(.72, .74, .76), day); int n = int(U.hz.z);
      for (int i = 0; i < n; i++) { float hw = U.pool[i].y + y * .36, q = sq((P.x - U.pool[i].x) / hw); I += U.color[i].rgb * U.pool[i].z * exp(-q * q) * (exp(-y / 24.) * .95 + exp(-y / 70.) * .12) * mix(1., .10, day); }
      I += irr(C, P) * mix(.62, .12, day);
      float3 k = alb * I; k *= mix(.55, 1., smoothstep(0., 5., y)) * (1. - .35 * smoothstep(60., 190., y) * (1. - day));
      float e = U.hz.y - P.x; k = mix(k, (alb * 1.25 + .02) * I * 1.15, 1. - smoothstep(5.8, 6.6, e)); k *= 1. - .55 * exp(-max(e - 6.4, 0.) / 1.6) * step(6.4, e);
      return float4(enc(k, F), 1.) * cov(C, -e);
    }

    """

    // MARK: a house: one agent. Boards and a gable, or brick and a flat top

    private static let wall = """
    struct Wall {
      float4 past;       // how quiet, y where now begins, how far back
      float4 at;         // middle x, width, eaves y, street y
      float4 roof;       // 0 gable 1 flat, its height, light from the street, plain (0..1)
      float4 body; float4 lit;      // lit.w: dim
    };
    fragment float4 streetWall(VO in [[stage_in]], constant Com &C [[buffer(0)]], constant Draw &D [[buffer(1)]], constant Wall &U [[buffer(2)]]) {
      float2 F = in.pos.xy, P = PT(C, F); float day = C.rail.y, hw = U.at.y * .5, x = P.x - U.at.x, rh = U.roof.y, t = U.at.w - P.y, d, edge; bool isFlat = U.roof.x > .5;
      if (isFlat) { d = max(abs(x) - hw, max(U.at.z - rh * .42 - P.y, P.y - U.at.w)); edge = P.y - (U.at.z - rh * .42); }
      else { float s = rh / hw, c = 1. / sqrt(1. + s * s); edge = (P.y - (U.at.z - rh) - abs(x) * s) * c; d = max(max(abs(x) - hw, P.y - U.at.w), -edge); }
      float a = cov(C, d); if (a <= 0.) discard_fragment();
      float3 body = U.body.rgb, alb = body; float pl = 1. - U.roof.w;
      if (isFlat) {
        float r = floor(t / 5.), j = abs(fract(t / 5.) - .5) * 2., m = (x + (fract(r * .5) > .25 ? 6. : 0.)) / 12.; alb *= mix(1., mix(1., .80, smoothstep(.72, .95, j)), pl);
        float hj = abs(fract(m) - .5) * 2.; alb *= mix(1., mix(1., .86, smoothstep(.90, .99, hj)), pl); alb *= 1. + .06 * pl * (fract(sin(r * 12.9 + floor(m) * 78.2) * 437.5) - .5);
      } else { float j = abs(fract(x / 7.6) - .5) * 2.; alb *= mix(1., mix(1., .70, smoothstep(.84, .98, j)), pl); }
      alb = mix(alb, mix(body, float3(.95, .92, .87), .84), U.roof.w * day);                                // opened by day: a light room, dark words
      float3 trim = mix(body, float3(.80, .77, .72), .42); float up = clamp(1. - t / 520., 0., 1.);
      float3 air = mix(float3(.050, .058, .078) * (1.15 - .35 * up), float3(.78, .80, .84), day);
      float3 L = air + U.lit.rgb * U.roof.z * (.20 * exp(-t / 30.) + .035 * exp(-t / 110.)) * mix(1., .15, day);
      float3 k = alb * L * mix(1., mix(.56, .94, day), U.roof.w);
      k = mix(k, trim * L * .92, smoothstep(hw - 3.6, hw - 3., abs(x)) * .8);                               // its corners
      if (isFlat) { k = mix(k, trim * L * 1.12, cov(C, edge - 7.) * step(0., edge)); k *= mix(.55, 1., smoothstep(0., 5., abs(edge - 7.) + step(edge, 7.) * 9.)); }
      else { k = mix(k, trim * L * 1.12, cov(C, edge - 4.6)); k *= mix(.58, 1., smoothstep(0., 5., edge - 4.6 + step(edge, 4.6) * 9.)); }
      k = mix(k, k * .45, cov(C, t - 7.));                                                                  // the stone it stands on
      float qz = U.past.x * (1. - smoothstep(U.past.y - 46., U.past.y + 4., P.y)); float3 far = skyAt(C, P.y) * mix(1.30, .96, day) + body * mix(.0085, .055, day);
      k = mix(k * U.lit.w, far * mix(U.lit.w, 1., day), qz * U.past.z);
      return float4(enc(k, F), 1.) * a;
    }

    """

    // MARK: a window: a stretch of time. As tall as it was long; its lamp hangs where it began

    private static let window = """
    struct Pane {
      float4 past;       // how quiet (nothing on the sill, no shine), how far back
      float4 glass;      // left, top, width, height
      float4 room;       // how bright, what was done, y of one clock mark, points between marks
      float4 more;       // there, marks, room at the foot (points), pointed at
      float4 color; float4 body;
      float4 frame;      // frame, lamp's size
    };
    fragment float4 streetWindow(VO in [[stage_in]], constant Com &C [[buffer(0)]], constant Draw &D [[buffer(1)]], constant Pane &U [[buffer(2)]]) {
      float2 F = in.pos.xy, P = PT(C, F), h = U.glass.zw * .5, q = P - U.glass.xy - h; float day = C.rail.y;
      float d = sdRB(q, h, 1.2), y = P.y - U.glass.y, H = U.glass.w, foot = H - y, b = U.room.x; float4 c = float4(0.); float3 col = U.color.rgb;
      float3 trim = mix(U.body.rgb, float3(.80, .77, .72), .45) * (mix(float3(.052, .060, .080), float3(.80), day) + col * b * .16 * (1. - day));
      over(c, trim * .9, cov(C, d - U.frame.x));
      // Glass with nobody behind it.
      float dg = (q.x + q.y * .6) / 34.; float3 off = mix(float3(.0085, .0115, .0175) * (1. + .45 * exp(-sq(fract(dg * .31 + .3) * 2.4 - 1.2) * 3.)), mix(float3(.20, .27, .33), float3(.34, .42, .48), clamp(1. - y / 90., 0., 1.)), day);
      // The room behind it.
      float lit = smoothstep(0., .05, b); float2 lp = float2(0., min(5.5, H * .3));
      float dl = length((float2(q.x, y) - lp) * float2(.80, 1.)), g = .40 + .62 * exp(-dl / 15.) + .42 * exp(-dl / 46.);
      g *= 1. - .30 * pow(abs(q.x) / h.x, 2.4); float fl = U.more.z;
      if (fl > 1.) { float yy = foot - 13., ax = abs(q.x) / (h.x * .62 + max(0., y) * .10); g = mix(g * .72, g * 1.02, exp(-ax * ax * ax)) + .30 * exp(-sq(q.x / (h.x * .72)) - sq(yy / 20.)); g *= mix(.90, 1., smoothstep(0., .8, abs(fract((q.x + h.x) / 11.) - .5) * 11.)); }
      float3 in1 = col * g * mix(.62, .86, day);
      // What the time went into, standing on the sill.
      int k = int(U.room.y + .5);
      if (k > 0 && H > 24. && fl < 1.) {
        float2 s = float2(q.x, foot); float z = clamp(H / 40., .72, 1.), t = 1e3; s /= z; float3 tc = float3(.030, .020, .014);
        if (k == 1) { float2 m = float2(abs(s.x), s.y); t = sdRB(m - float2(6.6, 4.2 + m.x * .10), float2(6.2, 4.2), 1.); t = max(t, -(m.x - .45)); }                                   // read: an open book
        else if (k == 2) { t = min(sdRB(s - float2(0., 6.6), float2(9., 5.6), 1.2), sdRB(s - float2(0., .7), float2(12., .8), .6)); }                                                // wrote: a screen
        else if (k == 3) { float i = clamp(floor((s.x + 10.) / 5.), 0., 3.); t = min(sdRB(s - float2(-7.5 + 5. * i, 7.), float2(1.7, 6.), 1.7), sdRB(s - float2(0., 3.), float2(11., 1.6), .5)); }   // tested: tubes in a rack
        else if (k == 4) { t = min(sdRB(float2(abs(s.x) - 5.1, s.y - 3.6), float2(4.7, 3.4), .7), sdRB(s - float2(0., 10.9), float2(4.7, 3.4), .7)); }                               // built: blocks
        else if (k == 5) { t = sdRB(s - float2(0., 7.6), float2(4.4, 7.4), 1.5); t = max(t, -sdRB(s - float2(0., 8.), float2(3.3, 5.5), .5)); }                                      // looked at the app: a phone
        in1 = mix(in1, tc * (1. + col * g * 1.5), cov(C, t * z) * .94 * (1. - U.past.x));
      }
      float3 gl = mix(off, in1, clamp(b, 0., 1.) * lit) + col * max(b - 1., 0.) * g * .3;
      gl *= mix(.50, 1., smoothstep(0., 3.4, y)) * mix(.66, 1., smoothstep(0., 2.6, h.x - abs(q.x)));
      gl += col * U.more.w * .10;
      // Its lamp.
      if (H > 11. && U.frame.y > .5) {
        float z = U.frame.y; float2 m = (float2(q.x, y) - float2(0., 1.)) / z; float sh = max(sdEl(m, float2(8., 5.2)), -m.y);
        gl = mix(gl, float3(.012, .012, .013) + col * b * .03, cov(C, sh * z) * mix(.35, 1., lit)); gl = mix(gl, col * float3(1.35, 1.30, 1.25) * b + off * .4, cov(C, sdEl(m - float2(0., 5.1), float2(6.6, 1.1)) * z) * lit);
      }
      // Its bars: every one is a mark of the clock.
      float3 bc = trim * mix(.42, .8, day); float my = abs(fract((P.y - U.room.z) / U.room.w + .5) - .5) * U.room.w - .55;
      if (fl < 1. || foot > fl) gl = mix(gl, bc, cov(C, my) * U.more.y * mix(1., .30, U.past.x));
      over(c, gl, cov(C, d));
      over(c, trim * 1.12, cov(C, sdRB(float2(q.x, q.y - h.y - U.frame.x * .5 - .3), float2(h.x + U.frame.x + 1.4, U.frame.x * .5 + .2), .5)) * step(fl, 1.));      // the sill
      c.rgb = mix(c.rgb, skyAt(C, P.y) * mix(1.6, .93, day), U.past.x * U.past.y);
      float od = max(d - U.frame.x, 0.); float3 sp = col * b * (.085 * exp(-od / 3.6) + .040 * exp(-od / 11.)) * (1. - c.a) * (1. - day) * (1. - smoothstep(5., 14., od)) * (1. - .85 * U.past.x);
      return (float4(enc(c.rgb, F), 1.) * c.a + float4(max(pow(max(sp, 0.), float3(1. / 1.5)) + (grain8(F) - .5) / 255. * step(.0008, sp.r), 0.), 0.)) * U.more.x;
    }

    """

    // MARK: the lighthouse, a bench, a letter, the pile, fog

    private static let misc = """
    struct Misc { float4 kind; float4 A; float4 B; float4 color; };
    fragment float4 streetMisc(VO in [[stage_in]], constant Com &C [[buffer(0)]], constant Draw &D [[buffer(1)]], constant Misc &U [[buffer(2)]]) {
      float2 F = in.pos.xy, P = PT(C, F); int kind = int(U.kind.x + .5); float4 A = U.A, B = U.B; float3 col = U.color.rgb; float day = C.rail.y;
      if (kind == 1) {                                   // the lighthouse: production. A x, lamp y, foot y, half width at the foot; B light
        float2 q = P - A.xy; float H = A.z - A.y, s = A.w / 26.; float4 c = float4(0.); float3 amb = mix(float3(.050, .058, .078), float3(.80, .82, .85), day);
        float t = clamp((q.y - 13. * s) / (H - 13. * s), 0., 1.), hw = mix(15.5, 26., pow(t, 1.25)) * s, n = clamp(q.x / hw, -1., 1.);
        float3 st = float3(.60, .585, .56) * (amb * (1.25 - .75 * abs(n + .18)) + col * B.x * .05 * exp(-max(q.y, 0.) / 46.) * (1. - day));
        float rock = sdEl(q - float2(2., H + 3.), float2(62., 13.) * s); over(c, float3(.050, .048, .050) * amb * 3.2 + col * B.x * .004, cov(C, max(rock, q.y - H - 8. * s)));
        over(c, st, cov(C, max(abs(q.x) - hw, max(13. * s - q.y, q.y - H))));
        over(c, st * .62, cov(C, max(abs(q.x) - hw - 1.6 * s, abs(q.y - H + 5. * s) - 5. * s)));
        over(c, float3(.10, .10, .105) * amb * 3. + col * B.x * .05 * (1. - day), cov(C, sdRB(q - float2(0., 12. * s), float2(19.5, 2.1) * s, 1.)));
        over(c, float3(.08) * amb * 3. + col * B.x * .03, cov(C, max(abs(abs(fract(q.x / (6.5 * s) + .5) - .5) * 6.5 * s) - .4, max(abs(q.x) - 18. * s, abs(q.y - 7. * s) - 3.6 * s))));
        over(c, float3(.08) * amb * 3. + col * B.x * .04, cov(C, sdRB(q - float2(0., 3.4 * s), float2(18.5, .6) * s, .3)));
        float gl = sdRB(q, float2(8.6, 9.8) * s, 1.); float3 lc = col * B.x * (.55 + 1.1 * exp(-dot(q, q) / (26. * s * s))) + float3(.02) * amb * 4.; over(c, mix(lc, mix(float3(.45, .55, .6), col, .35), day * .7), cov(C, gl));
        over(c, float3(1., .96, .90) * B.x * 1.3, cov(C, length(q / float2(1., 1.25)) - 3.1 * s) * min(B.x, 1.));
        over(c, float3(.05) * amb * 3., cov(C, max(abs(abs(q.x) - 4.6 * s) - .35 * s, gl)) * .8);
        over(c, float3(.11, .105, .105) * amb * 3. + col * B.x * .03, cov(C, max(sdEl(q - float2(0., -9.4 * s), float2(11., 8.6) * s), q.y + 9.4 * s)));
        over(c, float3(.10) * amb * 3., cov(C, min(length(q - float2(0., -19. * s)) - 1.5 * s, sdRB(q - float2(0., -23. * s), float2(.45, 4.) * s, .3))));
        return float4(enc(c.rgb, F), 1.) * c.a;
      }
      if (kind == 3) {                                   // the wood of a workshop's bench. A x middle, y top, half width, light; B its foot
        float y = P.y - A.y; float3 w = float3(.190, .122, .080); float g = exp(-sq((P.x - A.x) / (A.z * .80))); float3 I = mix(float3(.050, .058, .078), float3(.6), day) + col * A.w * (y < 2.4 ? 1.05 : .30) * g, k = w * I * (y < 2.4 ? 1.3 : 1.);
        return float4(enc(k, F), 1.) * cov(C, abs(P.x - A.x) - A.z) * step(0., y) * step(P.y, B.x);
      }
      if (kind == 4) {                                   // an old issue: a letter that nobody opened
        float2 q = (P - A.xy) / A.z; float px = A.z; float3 I = irr(C, P) + mix(float3(.17, .18, .20), float3(.95), day) + B.x * .12; float2 r = rot(.05) * (q - float2(0., -5.6)); float d = sdRB(r, float2(9.6, 5.8), .7);
        float4 c = float4(0.); over(c, float3(.70, .64, .53) * I, cov(C, d * px)); float f = abs(abs(r.x) * .62 - (r.y + 5.6)) - .28; over(c, float3(.36, .31, .24) * I, cov(C, max(f, max(d + .4, r.y - .4)) * px)); over(c, float3(.52, .16, .12) * I, cov(C, (length(r - float2(0., .2)) - 1.55) * px));
        return float4(enc(c.rgb, F), 1.) * c.a * B.y;
      }
      if (kind == 5) {                                   // what waits on others: a pile, nothing for you to do
        float2 q = (P - A.xy) / A.z; float px = A.z; float3 I = irr(C, P) + mix(float3(.085, .092, .105), float3(.8), day) + B.x * .12; float4 c = float4(0.); int n = min(int(A.w + .5), 8);
        for (int i = 0; i < n; i++) { float f = float(i); float2 r = q - float2(sin(f * 2.3) * 1.3, -1.15 - f * 2.15); over(c, mix(float3(.60, .56, .48), float3(.46, .42, .36), float(i & 1)) * I, cov(C, sdRB(r, float2(8.8, .86), .4) * px)); }
        return float4(enc(c.rgb, F), 1.) * c.a * B.y;
      }
      if (kind == 7) {                                   // fog: this could not be read, so it is not shown as good or bad. A middle x, y, half width, half height
        float2 q = (P - A.xy) / A.zw; float n = sin(q.x * 3.1 + q.y * 2.3 + 1.3) * .5 + sin(q.x * 5.7 - q.y * 4.1) * .3 + sin(q.x * 1.7 + q.y * 7.9 + .6) * .25, r = dot(q, q) * (1. + .22 * n), a = exp(-r * 1.9) * (1. - smoothstep(.55, 1.35, r)) * (.90 + .10 * n);
        float3 f = mix(float3(.040, .050, .064) * (1. + .30 * n), float3(.60, .65, .67), day); return float4(enc(f, F), 1.) * a * B.x * mix(1., .88, day);
      }
      return float4(0.);
    }

    // The kept street under the ones who move.
    fragment float4 streetKept(VO in [[stage_in]], texture2d<float> kept [[texture(0)]]) { return kept.read(uint2(in.pos.xy)); }

    """
}
