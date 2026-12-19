"""Validate the trusted build's model and metrics without deserializing the model."""

import argparse
import hashlib
import json
import math
from pathlib import Path


SOURCE = Path(__file__).resolve().parent
LABELS = ['assembly', 'dimensional', 'surface']


def verify_evaluation(metrics):
    if metrics.get('labels') != LABELS or metrics.get('test_counts') != dict.fromkeys(LABELS, 5):
        raise ValueError('Expected five held-out samples per class in the fixed label order')
    matrix = metrics.get('confusion_matrix')
    if not isinstance(matrix, list) or len(matrix) != len(LABELS):
        raise ValueError('Invalid confusion_matrix')
    for row in matrix:
        if (not isinstance(row, list) or len(row) != len(LABELS)
                or any(type(n) is not int or n < 0 for n in row) or sum(row) != 5):
            raise ValueError('Invalid confusion_matrix row')
    scores = metrics.get('f1_per_class')
    if not isinstance(scores, dict) or set(scores) != set(LABELS):
        raise ValueError('Invalid f1_per_class')
    for i, label in enumerate(LABELS):
        predicted = sum(row[i] for row in matrix)
        expected = 2 * matrix[i][i] / (5 + predicted)
        if (type(scores[label]) not in (int, float) or not 0 <= scores[label] <= 1
                or not math.isclose(scores[label], expected)):
            raise ValueError(f'Invalid F1 for {label}')
    if not math.isclose(metrics['f1_macro'], sum(scores.values()) / len(LABELS)):
        raise ValueError('Inconsistent f1_macro')


def verify_artifacts(path: Path) -> dict:
    metrics = json.loads((path / 'metrics.json').read_text(encoding='utf-8'))
    if not isinstance(metrics, dict) or metrics.get('passed') is not True:
        raise ValueError('Model did not pass the release gate')
    threshold, score = metrics.get('threshold'), metrics.get('f1_macro')
    if (type(threshold) not in (int, float) or type(score) not in (int, float)
            or not 0.7 <= threshold <= score <= 1):
        raise ValueError('Invalid threshold or f1_macro')
    for field, artifact in (
        ('model_sha256', path / 'model.joblib'),
        ('dataset_sha256', SOURCE / 'data/defects.csv'),
        ('training_code_sha256', SOURCE / 'train.py'),
    ):
        data = artifact.read_bytes()
        if not data or metrics.get(field) != hashlib.sha256(data).hexdigest():
            raise ValueError(f'{field} does not match {artifact.name}')
    if metrics.get('model_version') != metrics['model_sha256'][:16]:
        raise ValueError('model_version does not match model_sha256')
    verify_evaluation(metrics)
    return metrics


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('path', type=Path)
    print(json.dumps(verify_artifacts(parser.parse_args().path)))
