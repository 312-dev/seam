# Avatar edge anti-aliasing experiment (exp/avatar-aa)

Throwaway branch, not for merge. Goal: measure ways of drawing avatar circles on Android before
choosing a fix for jagged edges (Pixel, Seam 2.11.6: edge pixels quantised to 0/25/50/75/100 %,
mean |coverage error| 0.107 vs an ideal circle).

## Phase 1: engine source (Flutter 3.47.9, engine 89c39edfdfae)

**No Android SDF switch in 3.47.9.** `--impeller-use-sdfs` parses into `Settings` but Android
never copies it into `impeller::Flags`:

- `shell/common/switch_defs.h:304`, `switches.cc:563`: `--impeller-use-sdfs` sets
  `settings.impeller_use_sdfs`.
- iOS reads it from Info.plist `FLTEnableSDFs` (`FlutterDartProject.mm:189`) and passes it to
  `ios_context_metal_impeller.mm:19`; the embedder passes it at `embedder.cc:579,2320`.
- Android: `platform_view_android.cc:55-63` `CreateContextSettings` copies only
  `antialiased_lines`; `android_context_dynamic_impeller.cc:134-138` rebuilds the flags with
  only `antialiased_lines`; `android_context_gl_impeller.cc:86,91` passes `impeller::Flags{}`.
- `FlutterEngineFlags.java` has no SDF manifest key; `FlutterLoader.java:410-420` passes unknown
  command-line args through, so the arg reaches the shell and is then dropped.
- Upstream added it after 3.47.9: flutter/flutter#196056 (commit 72f018b8c3d7, 2026-11-11),
  manifest key `io.flutter.embedding.android.EnableSDFs` / arg `--impeller-use-sdfs`, wiring
  Vulkan and GLES. Not in 3.50.1, 3.50.2 or 3.51.0-0.3.pre (GitHub compare: diverged).

**What SDF covers** (`impeller/display_list/canvas.cc`, gated on `use_sdfs` and
`IsCompatibleWithSDFRendering`: anti_alias on, no mask blur, most blend modes): DrawLine (813),
DrawRect (953), DrawOval (1026), DrawRoundRect with all-circular corners (1114),
DrawRoundSuperellipse (1198), DrawCircle (1266). A color source (image shader, gradient) is
drawn through the SDF mask with SrcIn (2171-2216). **Clips are not covered**: `ClipGeometry`
(1292) has no SDF path, so `ClipPath`/`ClipRRect`/`ClipOval` stay at MSAA coverage either way.

**Already analytic without SDF:** `DrawCircle` (and `DrawOval` of a square, 994) with a solid
paint goes through `AttemptDrawAntialiasedCircle` (567, called at 1275): `circle.frag`
smoothsteps over about one pixel. It returns false for any `color_source`, so an image-shader
circle falls back to tessellated geometry (MSAA).

## Variants (lib/debug/avatar_aa_lab.dart)

| id | letters | photo |
|---|---|---|
| V0 | Avatar as shipped (RoundedSuperellipseBorder, ClipPath) | same |
| V0c | Avatar with `shapeBorder: CircleBorder()` | same |
| V1 | BoxDecoration circle, colour (drawCircle) | DecorationImage (clipPath oval) |
| V2 | CustomPainter drawCircle, solid | drawCircle with ImageShader |
| V2b | as V2 | saveLayer, solid drawCircle, image with BlendMode.srcIn |
| V3 | CPU 16x16-supersampled disc mask, drawn 1:1 | photo x mask, drawn 1:1 |
| V5 | ShaderMask dstIn, 1 px radial ramp, over the content | same, photo behind RepaintBoundary + fade-in |
| V4 | V0/V0c on an engine started with `--impeller-use-sdfs` (expected no-op on 3.47.9) | |

Build: `--dart-define=SEAM_AVATAR_AA_LAB=true`; app id `chat.fluffy.fluffychat.aalab`.
Launch: `am start -S -n chat.fluffy.fluffychat.aalab/chat.fluffy.fluffychat.MainActivity
[--es aa_mode bench --es aa_variant V1] [--ez aa_sdf true]`. Logcat: `AA_CELLS`, `AA_BENCH`.
Measurement: scratchpad `aa/measure.py` (self-tested: ideal circle 0.001, 4x MSAA 0.042 with 3
levels).

## Shape vs AA (measure.py `rse` columns, scratchpad/aa/rse.py, copied to tool/avatar_aa/)

The shipped `RoundedSuperellipseBorder(borderRadius: size/2)` on a square is mathematically a
circle: ratio 2 gives n = 2 and the arc closes on the same circle (rse.py "intended" weights:
0.000 px off). As coded, the conic weights skip the normalisation the comment describes
(`round_superellipse_param.cc` SuperellipseBezierFactors: at n = 2 weight1 = 0.7078, weight2 =
8.3194 instead of 1.001 and 0.975), but the curve moves only -0.008..+0.011 px at 48 dp.

What does change the shape is flattening: the path tessellator cuts each curve into
ceil(Wang's formula, precision 4) chords (`wangs_formula.cc:14`, `path_tessellator.cc:251-269`,
scale = transform max basis, `fill_path_geometry.cc:46-48`). At 48 dp on a 2.625 dpr screen
(r = 63 px) that is 2 + 5 + 4 segments per octant, an 88-gon whose edge sits up to 0.221 px
(mean 0.125 px) inside the circle; 72 dp: 0.213 / 0.121; 32 dp: 0.147 / 0.084.

Synthetic check (r = 63 px, scored against the circle / against the flattened RSE):
ideal circle 0.001 / 0.063; 4x MSAA circle 0.042 / 0.073; ideal RSE polygon 0.062 / 0.001;
4x MSAA RSE polygon 0.072 / 0.042. So on V0, roughly 0.03 of the circle-scored error is shape
and 0.04 is 4x MSAA; the Pixel's 0.107 leaves about 0.035 unexplained by both (candidates:
sub-pixel offset, which the `fit` columns absorb, or a sample pattern other than the
rotated grid used here). To split the Pixel number, run measure.py on that screenshot with a
cells file `{"cells": {"pixel": [left, top, width]}}` in device px.

## Pixel baseline (coordinator's run of measure.py on the 2.11.6 store build)

48 dp letter avatars gloria / sal / way: `rse_fit` mean 0.039 / 0.037 / 0.044, max about 0.29,
3 partial levels, all within 0.04 of 25/50/75 %. Same as the synthetic 4x MSAA RSE polygon
(0.042), so the residual is 4x MSAA on the flattened outline; the earlier 0.107 was shape plus a
sub-pixel offset of the hand-picked cells. **A variant must beat about 0.04 and 3 levels.**

## Phase 2 edge results (emulator-5580, AVD seam36, API 36, 1080x2400 @ 420 dpi, debug build)

The emulator runs Impeller on OpenGLES with no MSAA: clip and path variants come out fully
aliased (0 partial pixels), so it does not reproduce the Pixel's 4-level pattern. Analytic
variants are comparable across devices. 48 dp, mean / max |error| vs the shape drawn:

| variant | letter | photo |
|---|---|---|
| V0 (rse_fit) | 0.114, aliased | 0.114, aliased |
| V0c | 0.121, aliased | 0.121, aliased |
| V1 | 0.011 / 0.067, 36 levels | 0.121, aliased |
| V2 | 0.011 / 0.067 | 0.121, aliased |
| V2b | 0.011 / 0.067 | 0.011 / 0.064 |
| V3 | 0.003 / 0.017 | 0.001 / 0.006 |

Logcat cuts the AA_CELLS line at about 1000 characters; scratchpad `aa/mkcells.py` recomputes
the layout (checked against the 12 cells that survive). The emulator process exited during the
second cold start (SDF pass, about 19:34); V4, the profile build and the bench are not done, and
aalab is still installed in AVD seam36.

## Production sketch: V2b in lib/widgets/avatar.dart (not built)

Today every avatar is `Material(shape) > ClipPath(_InnerShapeClipper) > content`; the clip is
the jagged edge (MSAA on the Pixel, none on the GLES emulator).

- **When it applies:** only when the outline is a circle: the default shape (a
  `RoundedSuperellipseBorder` whose radius is half the size, which is a circle, see above) or a
  `CircleBorder`, with no border side. Spaces (`AppConfig.spaceBorderRadius` 11 dp rounded
  squares, chat_list_item.dart:408-421, space_view.dart:395, chat_list_body.dart:1339) and the
  small bordered space badge (chat_list_item.dart:462) keep the ClipPath: their corners are not
  circles, and `drawRSuperellipse` without SDF is tessellated (MSAA) too.
- **Letters:** drop the ClipPath and the coloured `Container`; paint the fill with one
  solid `drawCircle` (a `DecoratedBox(BoxDecoration(shape: BoxShape.circle, color: ...))` takes
  that path, `box_decoration.dart:431-438`) and put the initials or the number icon on top.
  No layer, no clip: measured 0.011 mean (V1/V2 letters).
- **Photos:** the content is a widget subtree (`MxcImage`: cache, fade, placeholder, Lottie and
  GIF animation; `Image.memory` for address-book photos), so the lab's V2b (a `CustomPainter`
  drawing a `ui.Image`) cannot be dropped in as is. Two ways to keep the subtree:
  1. A render object that paints the child into `saveLayer`, then a solid `drawCircle` with
     `BlendMode.dstIn`, then `restore`. Only safe while the child does not need compositing
     (a fade or Lottie with its own layer would split the canvas), so it needs a fallback.
  2. `ShaderMask(blendMode: dstIn)` whose shader is a `RadialGradient` going from opaque to
     transparent across one device pixel at the radius. That is a layer (`ShaderMaskLayer`), so
     it composes with any child. Same edge model as circle.frag (a linear ramp about 1 px wide).
     **Not measured:** it would need a V5 row in the lab before it is trusted.
  Either way the `ColoredBox` backdrop stays inside the mask, the presence dot stays outside,
  and both photo paths cost one offscreen layer per visible avatar (same as V2b).
- **Touches:** `Avatar.build` (choose the circle path), a new mask widget or render object,
  `_InnerShapeClipper`/`_halfBorder` kept for the non-circular shapes, and the comment block
  about the fringe (avatar.dart: "Only the border is painted outside the clip ..."), which
  has to describe the mask instead.

## V3 memory per cached avatar (2.625 dpr, RGBA8 premultiplied, no mipmaps)

| size | px | baked image |
|---|---|---|
| 32 dp | 84 x 84 | 28,224 B (27.6 KiB) |
| 48 dp | 126 x 126 | 63,504 B (62.0 KiB) |
| 72 dp | 189 x 189 | 142,884 B (139.5 KiB) |

That is per avatar per size, for the CPU-side bytes during the bake and again for the GPU
texture. On top of the decoded thumbnail the image cache already holds at the same size
(`cacheWidth = size * dpr`), unless the baked copy replaces it, so a photo costs roughly 2x
today's. Letter discs: 12 colour buckets (`string_color.dart` `_hues`) x sizes, but letters do
not need V3 (V1/V2 already measure 0.011). Bake time: 44 ms for the first 48 dp disc in a debug
(JIT) build; not measured in profile or release. At 3.5 dpr every figure grows by
(3.5 / 2.625)^2 = 1.78x.

## Pixel results (Pixel 10 Pro, 1080x2410 @ 420 dpi, Impeller Vulkan, arm64 profile build)

Edges, mean / max |error| vs the shape drawn (V0: rse_fit; others: fitted circle), 72 ; 48 ; 32 dp:

| variant | letter | photo | levels (48 dp) |
|---|---|---|---|
| V0 shipped | 0.040 ; 0.042 ; 0.044 (max 0.21-0.27) | same | 3, all at 25/50/75 % |
| V0c, V1/V2 photo | 0.044-0.050 | 0.045-0.050 | 3 |
| V1/V2/V2b letter | 0.018 ; 0.013 ; 0.014 (max 0.06-0.11) | | 33 |
| V2b photo | | 0.022 ; 0.015 ; 0.015 (max 0.09-0.16) | 32 |
| V3 | 0.003 (max 0.018) | 0.001 (max 0.006) | 36-48 |
| V5 | 0.031 ; 0.029 ; 0.027 (max 0.21-0.23) | 0.018 ; 0.014 ; 0.014 | 25-30, clustered |

Scroll bench (400-row list of 48 dp avatars, 2 x 2 linear 8 s passes, FrameTiming, 120 Hz so
8.33 ms budget, one run each):

| variant | frames | jank | raster p50 / p90 / p99 ms | build p90 ms |
|---|---|---|---|---|
| V0 | 3779 | 17 | 3.73 / 4.59 / 5.85 | 2.95 |
| V2b | 3817 | 206 | 4.83 / 7.86 / 9.62 | 2.73 |
| V3 | 3793 | 17 | 3.31 / 4.14 / 4.97 | 2.66 |
| V5 | 3857 | 548 | 6.55 / 8.75 / 10.86 | 2.36 |

`dumpsys gfxinfo` saw only 60 HWUI frames per run (the window chrome, not Flutter's surface),
so it says nothing here. V3's bench is a best case: every row shares one baked photo and one
disc per colour (bake under 1 ms in AOT, rounded to 0).

## State

- [x] Phase 1 source findings
- [x] Lab built in code, analyze pending
- [x] Phase 2 edges on emulator (GLES, no MSAA; V4 and bench skipped by coordinator)
- [x] V5 added (code only, not analyzed or built: Windows memory)
- [x] Pixel run done; aalab uninstalled from the phone (pm list packages | grep aalab empty)
