# Sourced from the repository root. Both macOS apps use the same verified CPU models.
cache="$PWD/build/lab-assets"
runtime="$cache/onnxruntime-osx-arm64-1.23.2"
mkdir -p "$cache"

verify() {
    echo "$2  $1" | shasum -a 256 -c - >/dev/null
}
fetch() {
    if [[ ! -f "$cache/$1" ]] || ! verify "$cache/$1" "$2"; then
        echo "Downloading $1…"
        curl -fsSL --retry 3 --max-time 300 "$3" -o "$cache/$1.part"
        verify "$cache/$1.part" "$2"
        mv "$cache/$1.part" "$cache/$1"
    fi
}
fetch runtime.tgz b4d513ab2b26f088c66891dbbc1408166708773d7cc4163de7bdca0e9bbb7856 \
    https://github.com/microsoft/onnxruntime/releases/download/v1.23.2/onnxruntime-osx-arm64-1.23.2.tgz
fetch pose.zip 7673922e531014906ca4f0f239b7e233b740146a10b632deaa2a28d45470d802 \
    https://download.openmmlab.com/mmpose/v1/projects/rtmposev1/onnx_sdk/rtmpose-s_simcc-body7_pt-body7_420e-256x192-acd4a1ef_20230504.zip
fetch depth.onnx afb6a5c28f3b6bf1618c6e43f02073ef9dfdc70e937502d51603e57b0a1df10c \
    https://huggingface.co/onnx-community/depth-anything-v2-small/resolve/4472b7362082ad9968fee890ca0f1e5aca36b93d/onnx/model.onnx
fetch blazepose.onnx 9d89c599319a18fb7d2e28451a883476164543182bafca5f09eb2cf767ed2f3f \
    https://huggingface.co/opencv/pose_estimation_mediapipe/resolve/8cd55743af63a8578effaf144a68cb58f6450fe9/pose_estimation_mediapipe_2023mar.onnx
fetch BlazePose-LICENSE 58d1e17ffe5109a7ae296caafcadfdbe6a7d176f0bc4ab01e12a689b0499d8bd \
    https://huggingface.co/opencv/pose_estimation_mediapipe/resolve/8cd55743af63a8578effaf144a68cb58f6450fe9/LICENSE
tar -xzf "$cache/runtime.tgz" -C "$cache"
unzip -p "$cache/pose.zip" '*/end2end.onnx' > "$cache/pose.onnx"
verify "$cache/pose.onnx" 9aeb635b83f86aea45cf45d85798f7eba1a162de8e0d721c44e54fe5eebaf47d

copy_pose_assets() {
    local contents="$1"
    mkdir -p "$contents"/{Frameworks,Resources}
    cp "$cache"/{pose.onnx,depth.onnx,blazepose.onnx,BlazePose-LICENSE} "$contents/Resources/"
    cp Resources/ModelNotices.txt "$contents/Resources/"
    cp "$runtime"/{LICENSE,ThirdPartyNotices.txt} "$contents/Resources/"
    cp "$runtime/lib/libonnxruntime.1.23.2.dylib" "$contents/Frameworks/"
}
