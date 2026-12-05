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

## State

- [x] Phase 1 source findings
- [x] Lab built in code, analyze pending
- [ ] Phase 2: waiting for emulator-5580 hand-off
