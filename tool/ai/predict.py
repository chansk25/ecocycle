"""Reference external TFLite inference with hash verification and abstention."""
import argparse
import json
import sys

sys.dont_write_bytecode = True
from ai_common import (decisions, external, load_rgb, quality_reason, read_json, sha256)
from train import lite_predict, tensorflow


def main():
    from PIL import Image, ImageOps
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--model-dir', required=True)
    p.add_argument('--image', required=True, help='Real local image within the external screen_damage root')
    p.add_argument('--confirmed-front-screen', action='store_true', help='Record explicit confirmation of a complete phone-front view for the crack-only pilot')
    args = p.parse_args()
    model_dir, image_path = external(args.model_dir), external(args.image)
    metadata = read_json(model_dir / 'screen_damage_metadata.json')
    model_path = model_dir / 'screen_damage.tflite'
    if sha256(model_path) != metadata['model_sha256']:
        raise ValueError('Model SHA256 does not match its metadata')
    with Image.open(image_path) as im:
        width, height = ImageOps.exif_transpose(im).size
    row = {'filepath': str(image_path), 'width': width, 'height': height}
    rgb = load_rgb(row)
    reason = quality_reason(row, rgb)
    if (metadata.get('requires_front_screen_confirmation') or metadata.get('status') == 'experimental_crack_only_academic_pilot') and not args.confirmed_front_screen:
        reason = 'front_screen_confirmation_required'
    if reason:
        output = {'decision': 'inconclusive', 'reason': reason, 'inference_performed': False}
    else:
        tf = tensorflow(20261106, 2)
        probabilities = lite_predict(tf, model_path, [rgb], metadata['labels'])
        decision = decisions(probabilities, metadata['labels'], metadata['thresholds'])[0]
        output = {'decision': decision, 'probabilities': dict(zip(metadata['labels'], probabilities[0].tolist())),
                  'inference_performed': True, 'reason': 'frozen_thresholds_and_not_screen_rejection'}
    output.update({'model_version': metadata['model_version'], 'model_sha256': metadata['model_sha256'],
                   'image_sha256': sha256(image_path), 'advisory_only': True, 'changes_pricing': False,
                   'production_approved': False})
    print(json.dumps(output, indent=2))


if __name__ == '__main__':
    main()
