# Shift Lab

Shift Lab compares three upper-body skeletons on the same isolated person in each frame. Can a front camera distinguish a recline from moving the chair back, and can it detect a head moving forward while the torso leans back?

## Run on this Mac

Open **build/Shift Lab.app**. It starts with a bundled NASA photo and the camera off. The menu-bar app and its settings, traces, and notifications are independent.

- **Guided test** — Pause any app using the built-in camera, including Shift. Click **Start camera**, then **Guided test · 40s**. Follow the five prompts. Each step allows about four seconds to move and four seconds to hold still. The camera stops when the summary appears. Compare **Recline** and **Slide back**, then **Lean forward** and **Head forward**. Each 3D column shows its own torso and head changes and the number of successful reconstructions out of all attempts. A 2D success alone cannot fill a 3D cell.
- **Free comparison** — Choose **Set reference** while sitting comfortably. Hold for five accepted samples. The display compares a rolling median of up to three samples against that reference. Try leaning back while bringing your head toward the screen. Look for a negative torso change and positive head change. **Reset** clears the reference. **Stop camera** stops capture and drops the current frame.
- **Photo pairs** — **Open photo…**, set the first picture as the reference, then open a second photo. Use the same camera, crop and zoom. Switching between camera, photos and sample clears the reference.

Face the screen with both shoulders and some upper chest visible. Start close to the center of the frame. In a crowd the app prefers a prominent, central face. It uses nose position and shoulder width to associate consecutive camera frames. Restart the camera to reacquire a different position. This is geometric tracking. People crossing or overlapping can still confuse it.

**All three** shows the three estimates with one shared front-to-side slider. Switch the left panel between the source image and subject depth. The orange dot marks the estimated neck base at the shoulder center. The dashed line extends the torso axis. Orange connects the neck base to the head. The small tip is the nose for RTMPose and BlazePose, and the crown for Apple. Each diagram is scaled to fit. Compare changes relative to each method’s own reference.

**RTMPose + BlazePose** in the camera picker compares the depth reconstruction with BlazePose. This mode skips Apple 3D in live preview and the guided test. It keeps the same person selection, masking and neutral calibration.

**BlazePose** in the camera picker skips Apple 3D and depth inference. It still uses the shared person selection. **2D + depth** shows the original image and depth side by side and skips the skeletons. Select a mode before setting a reference. The guided test uses all three methods unless you choose **RTMPose + BlazePose**.

Avoid moving the laptop or changing camera zoom. With a tight crop the app may only compare head depth against shoulders. In that case the app withholds torso labels. Different lighting, a swivel, or a change in camera framing can shift the results.

## Rebuild and check

From the repository root on an Apple silicon Mac with Swift 6 and the macOS 26 SDK or later, run

```sh
./scripts/build-lab.sh --test
open "build/Shift Lab.app"
```

The script downloads the pinned runtime, models and example on first build, verifies SHA-256 digests, then creates an ad hoc signed, sandboxed app. The lab package uses the same camera authorization and busy checks as Shift. The test command checks masking before resizing, background independence, head versus torso changes, guided timing and missing data. It exercises the models on the bundled photo, a two-person composite, and a blank frame. It does not open the camera.

For a camera-free benchmark use `"build/Shift Lab.app/Contents/MacOS/ShiftLab" --benchmark`. It repeats the bundled sample after a warm-up and prints median times for seven runs. It also measures drift when the same photo is scaled down within a 1280 × 720 canvas. The scale check holds posture fixed. A real chair slide changes perspective too.

For an optional ten-sample diagnostic using the **built-in camera**, run the following command. It prints numerical results and status to the terminal.

```sh
"build/Shift Lab.app/Contents/MacOS/ShiftLab" --camera-check
```

Camera mode keeps the camera active during comparison. After warm-up, it selects one frame from each roughly 450 ms burst by clipped pixels and local edge contrast. Only the newest waiting frame is retained. The left preview and pose detector use the exposure-adjusted frame. Before any depth or 3D estimator runs, [Vision person instance masks](https://developer.apple.com/videos/play/wwdc2023/111241/) isolate the person at the selected nose. Shift Lab checks both inner shoulders and rejects merged faces. Pixels outside the selected upper body are replaced with a fixed gray before resizing. All 3D methods share a 512 × 512 cutout spanning 2.2 shoulder widths. Its scale follows the person so the background and framing vary less when they move. The 2D scale measurements stay in the original frame. The depth display, color scale and measurements exclude those pixels. When isolation fails the app skips depth and 3D, keeping 2D measurements only for a clear single face. The lab has no network entitlements and writes no camera images, personal baselines or trial history.

## Reading the comparison

- **2D pose** uses [RTMPose-S Body7](https://github.com/open-mmlab/mmpose/tree/main/projects/rtmpose) with a face-guided crop and a fallback crop. Eye spacing and shoulder span remain separate fractions of image width, preserving scale changes. The frame-wide Vision 2D indicator separately checks for a nose and both shoulders at 0.35 confidence. It measures landmark availability.
- **Pose + depth** uses the [Depth Anything V2 Small ONNX export](https://huggingface.co/onnx-community/depth-anything-v2-small). The model runs on the isolated crop at 280 × 280. The dots indicate sampling locations. Higher values mean nearer. For each region the comparison uses `(region − chest) / (P95 − P05)` where the percentiles are taken over the isolated subject’s inverse depth. This cancels a common scale and offset but remains sensitive to changing silhouettes. The head-to-shoulder signal uses the same denominator. Values are dimensionless. The depth time excludes segmentation. The color scale adapts independently per frame.
- **RTMPose + depth** lifts 2D joints into a relative 3D skeleton. X and Y use shoulder widths. For Z the prototype assigns 0.4 shoulder widths to one P95–P05 range of subject inverse depth. This gain is a heuristic. Each ear uses a patch shifted 28% toward the nose to avoid background. The ear midpoint represents the head. The shoulders use separate inward patches. The upper chest uses the median of at least two of three patches. Low-confidence ears or insufficient chest support suppress this reconstruction. The separate depth row can still show head movement relative to shoulders.
- **Apple 3D** runs [Vision 3D](https://developer.apple.com/documentation/vision/identifying-3d-human-body-poses-in-images) on the same masked frame. It transforms the model’s spine, shoulders, head center and crown into the camera’s coordinate system. The projected head must agree with the selected face.
- **BlazePose** uses [OpenCV Zoo’s MediaPipe Pose ONNX model](https://github.com/opencv/opencv_zoo/tree/main/models/pose_estimation_mediapipe) (5.6 MB, Apache 2.0). The selected upper body determines the padded 256 × 256 crop. One network outputs [3D world landmarks](https://ai.google.dev/edge/mediapipe/solutions/vision/pose_landmarker) with no depth map or Apple 3D input. Its image landmarks provide presence, visibility and nose alignment checks. The head is the midpoint of the ears. The torso axis runs from the inferred hip midpoint to the shoulders. Hips lie outside this cutout, so the pitch can be biased. All three methods still depend on the same RTMPose selection and Vision mask.
- **Angles** use positive Z toward the camera and positive Y up. Torso tilt is the signed angle of the torso axis from vertical in the YZ plane. Head relative to torso is the angle of the neck-base-to-head segment minus torso tilt. The app compares each to its own neutral hold. A change past ±6° for the torso or ±7° for the head triggers a direction label. These are estimates from proxies, especially for the relative-depth skeleton. They do not measure vertebra positions or clinical neck angles.
- **Timings** on the three diagrams exclude camera capture, subject selection and masking. The RTMPose + depth time includes the depth pass shown below it. That pass runs once. Apple 3D runs alongside the ONNX models on the same isolated cutout, so the stage times can overlap. The first frame can include model loading.
- **Summary** uses per-method medians. Each hold requires three accepted upper-body samples and at least half its attempts. Each 3D result additionally needs three complete skeletons, at least half of all attempts and a majority of accepted 2D samples, in both the neutral and current holds. The headers count complete skeletons over the test. A method that misses neutral still shows its frame counts but cannot report changes. Methods may summarize different subsets of the same frames. Prompts only label the holds.

The change thresholds in `Comparison.swift` are exploratory. Model coverage is different from accuracy on labeled movement trials. A fixed frontal RGB image can remain ambiguous even when all three methods return a result.

The Lab keeps model sessions warm while live. Ending a guided test, stopping the camera, switching modes or completing a still-photo analysis releases those sessions. The selected image or visualization remains visible in memory until the source changes.

The lab uses [ONNX Runtime 1.23.2](https://github.com/microsoft/onnxruntime/releases/tag/v1.23.2) on CPU. The example is the [NASA photograph of astronaut Eileen Collins](https://scikit-image.org/docs/stable/api/skimage.data.html#skimage.data.astronaut) distributed by scikit-image. This is a local development build. Review model and dataset redistribution terms before shipping.
