"""Generate Android test tensors with PaddleX 3.7.2 and OpenCV 4.10.0.84."""

import gzip
import json
from pathlib import Path

import cv2
import numpy as np
from paddlex.inference.models.text_detection.processors import DetResizeForTest, NormalizeImage
from paddlex.inference.models.text_recognition.processors import OCRReisizeNormImg, ToBatch


def image(height, width):
    y, x = np.indices((height, width))
    return np.stack(
        ((7 * x + 11 * y) % 256, (13 * x + 5 * y + 37) % 256, (3 * x + 19 * y + 91) % 256),
        axis=-1,
    ).astype(np.uint8)


def save_tensor(path, tensor):
    with path.open("wb") as output:
        with gzip.GzipFile(fileobj=output, mode="wb", filename="", mtime=0) as file:
            file.write(np.asarray(tensor, dtype="<f4").tobytes())


def main():
    dest = Path(__file__).resolve().parents[1] / "android" / "app" / "src" / "androidTest" / "assets" / "paddle_reference"
    dest.mkdir(parents=True, exist_ok=True)
    crops = [image(11, 17), image(31, 231), image(4, 280)]
    names = ["narrow", "fractional", "wide"]
    preprocess = OCRReisizeNormImg(rec_image_shape=[3, 48, 320])
    processed = preprocess(crops)
    metadata = {}
    for name, crop, tensor in zip(names, crops, processed):
        if not cv2.imwrite(str(dest / f"{name}.png"), crop):
            raise RuntimeError(f"Unable to write {name}")
        save_tensor(dest / f"{name}.f32.gz", tensor[None])
        metadata[name] = list(tensor[None].shape)
    batch = ToBatch()(processed)[0]
    save_tensor(dest / "batch.f32.gz", batch)
    metadata["batch"] = list(batch.shape)
    for name, det_image in [("det", image(37, 51)), ("det_tiny", image(19, 9))]:
        if not cv2.imwrite(str(dest / f"{name}.png"), det_image):
            raise RuntimeError(f"Unable to write {name}.png")
        resized, _ = DetResizeForTest(
            limit_side_len=64, limit_type="min", max_side_limit=4000
        ).resize(det_image, 64, "min", 4000)
        normalized = NormalizeImage(
            scale=1 / 255, mean=[.485, .456, .406], std=[.229, .224, .225], order="hwc"
        )([resized])[0]
        det_tensor = normalized.transpose(2, 0, 1)[None]
        save_tensor(dest / f"{name}.f32.gz", det_tensor)
        metadata[name] = list(det_tensor.shape)
    (dest / "shapes.json").write_text(json.dumps(metadata, indent=2), encoding="utf-8")


if __name__ == "__main__":
    main()
