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

## State

- [x] Phase 1 source findings
- [x] Lab built in code, analyze pending
- [ ] Phase 2: waiting for emulator-5580 hand-off
