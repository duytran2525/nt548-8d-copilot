import hashlib
import json
import os
from pathlib import Path
import runpy
import sys
import tempfile
import unittest
from unittest.mock import patch

import joblib


ML = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ML))
from verify_artifacts import verify_artifacts


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


class ArtifactTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.model_path = self.root / 'model.joblib'
        self.metrics_path = self.root / 'metrics.json'
        # Exercise the verifier without training a second release model in CI.
        joblib.dump({'fixture': True}, self.model_path)
        labels = ['assembly', 'dimensional', 'surface']
        self.metrics = {
            'passed': True, 'threshold': 0.7, 'f1_macro': 1.0,
            'dataset_sha256': sha256(ML / 'data/defects.csv'),
            'training_code_sha256': sha256(ML / 'train.py'),
            'model_sha256': sha256(self.model_path),
            'model_version': sha256(self.model_path)[:16],
            'labels': labels,
            'test_counts': dict.fromkeys(labels, 5),
            'f1_per_class': dict.fromkeys(labels, 1.0),
            'confusion_matrix': [[5, 0, 0], [0, 5, 0], [0, 0, 5]],
        }
        self.write_metrics()

    def write_metrics(self, **updates):
        self.metrics_path.write_text(json.dumps(self.metrics | updates), encoding='utf-8')

    def test_accepts_verified_metrics_without_deserialization(self):
        with patch('joblib.load') as load:
            self.assertEqual(verify_artifacts(self.root), self.metrics)
            load.assert_not_called()

    def test_rejects_changed_byte_before_service_load(self):
        data = bytearray(self.model_path.read_bytes())
        data[-1] ^= 1
        self.model_path.write_bytes(data)
        with patch.dict(os.environ, MODEL_ARTIFACTS=str(self.root)), \
                patch.dict(sys.modules, flask=unittest.mock.Mock()), patch('joblib.load') as load:
            with self.assertRaisesRegex(ValueError, 'model_sha256'):
                runpy.run_path(str(ML / 'service.py'))
            load.assert_not_called()

    def test_missing_file(self):
        for path in (self.model_path, self.metrics_path):
            with self.subTest(file=path.name):
                data = path.read_bytes()
                path.unlink()
                with self.assertRaises(FileNotFoundError):
                    verify_artifacts(self.root)
                path.write_bytes(data)

    def test_rejects_empty_model_even_with_matching_hash(self):
        self.model_path.write_bytes(b'')
        digest = sha256(self.model_path)
        self.write_metrics(model_sha256=digest, model_version=digest[:16])
        with self.assertRaisesRegex(ValueError, 'model_sha256'):
            verify_artifacts(self.root)

    def test_rejects_malformed_metrics(self):
        for raw in ('{', '[]', 'null'):
            with self.subTest(raw=raw):
                self.metrics_path.write_text(raw, encoding='utf-8')
                with self.assertRaises(ValueError):
                    verify_artifacts(self.root)

    def test_required_metrics(self):
        for key in self.metrics:
            with self.subTest(missing=key):
                incomplete = self.metrics.copy()
                del incomplete[key]
                self.metrics_path.write_text(json.dumps(incomplete), encoding='utf-8')
                with self.assertRaises(ValueError):
                    verify_artifacts(self.root)

    def test_rejects_invalid_gate_and_swapped_provenance(self):
        for key, values in {
            'passed': [False, 'true', 1],
            'threshold': [0.69, True, 1.1, '0.7', None, float('nan')],
            'f1_macro': [0.69, True, 1.1, '1', float('nan'), float('inf')],
            'model_sha256': [self.metrics['model_version'] + '0' * 48],
            'model_version': ['deadbeefdeadbeef', self.metrics['model_sha256']],
            'dataset_sha256': ['a' * 64],
            'training_code_sha256': ['b' * 64],
            'labels': [list(reversed(self.metrics['labels']))],
            'test_counts': [{'assembly': 15}],
            'confusion_matrix': [[], [[6, 0, 0], [0, 5, 0], [0, 0, 5]]],
            'f1_per_class': [self.metrics['f1_per_class'] | {'surface': 0.5}],
        }.items():
            for value in values:
                with self.subTest(field=key, value=value):
                    self.write_metrics(**{key: value})
                    with self.assertRaises(ValueError):
                        verify_artifacts(self.root)

    def test_measured_score_must_also_meet_stricter_threshold(self):
        metrics = dict(confusion_matrix=[[4, 1, 0], [1, 4, 0], [0, 0, 5]],
                       f1_per_class={'assembly': 0.8, 'dimensional': 0.8, 'surface': 1},
                       f1_macro=2.6 / 3)
        self.write_metrics(**metrics)
        self.assertEqual(verify_artifacts(self.root)['f1_macro'], 2.6 / 3)
        self.write_metrics(**metrics, threshold=0.9)
        with self.assertRaises(ValueError):
            verify_artifacts(self.root)
