import argparse
import csv
import hashlib
import json
from collections import Counter
from pathlib import Path

import joblib
from sklearn.dummy import DummyClassifier
from sklearn.feature_extraction.text import TfidfVectorizer
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import confusion_matrix, f1_score
from sklearn.pipeline import make_pipeline


LABELS = ['assembly', 'dimensional', 'surface']


def load_splits(path):
    with path.open(encoding='utf-8', newline='') as file:
        rows = list(csv.DictReader(file))
    texts = [' '.join(row['description'].lower().split()) for row in rows]
    if not all(texts) or len(set(texts)) != len(texts):
        raise ValueError('Descriptions must be nonempty and unique across the train/test split')
    if len({row['case_id'] for row in rows}) != len(rows):
        raise ValueError('Case IDs must be unique')
    if any(row['split'] not in {'train', 'test'} for row in rows):
        raise ValueError('Each case must have a fixed train or test split')
    splits = [[(row['description'], row['label']) for row in rows if row['split'] == split]
              for split in ('train', 'test')]
    for split in splits:
        if {label for _, label in split} != set(LABELS):
            raise ValueError('Every supported label must be represented in both splits')
    if Counter(label for _, label in splits[1]) != dict.fromkeys(LABELS, 5):
        raise ValueError('The fixed test set must have five samples per label')
    return splits


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--data', type=Path, default=Path(__file__).parent / 'data/defects.csv')
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--threshold', type=float, default=0.7)
    parser.add_argument('--majority-baseline', action='store_true')
    args = parser.parse_args()
    if not 0.7 <= args.threshold <= 1:
        parser.error('threshold must be in [0.7, 1]')

    train, test = load_splits(args.data)
    train_text, train_labels = zip(*train)
    test_text, test_labels = zip(*test)
    classifier = (DummyClassifier(strategy='most_frequent') if args.majority_baseline
                  else LogisticRegression(max_iter=500, random_state=548))
    model = make_pipeline(
        TfidfVectorizer(analyzer='char_wb', ngram_range=(3, 5), sublinear_tf=True),
        classifier,
    )
    model.fit(train_text, train_labels)
    predictions = model.predict(test_text)
    scores = f1_score(test_labels, predictions, labels=LABELS, average=None)
    score = float(scores.mean())
    dataset_sha = hashlib.sha256(args.data.read_bytes()).hexdigest()
    model_path = args.output / 'model.joblib'
    args.output.mkdir(parents=True, exist_ok=True)
    model_path.unlink(missing_ok=True)
    passed = score >= args.threshold
    metrics = {
        'dataset_sha256': dataset_sha,
        'training_code_sha256': hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
        'train_counts': dict(Counter(train_labels)),
        'test_counts': dict(Counter(test_labels)),
        'classifier': type(classifier).__name__,
        'labels': LABELS,
        'confusion_matrix': confusion_matrix(test_labels, predictions, labels=LABELS).tolist(),
        'f1_per_class': dict(zip(LABELS, scores.tolist())),
        'f1_macro': score,
        'threshold': args.threshold,
        'passed': passed,
    }
    if passed:
        joblib.dump(model, model_path)
        metrics['model_sha256'] = hashlib.sha256(model_path.read_bytes()).hexdigest()
        metrics['model_version'] = metrics['model_sha256'][:16]
    (args.output / 'metrics.json').write_text(json.dumps(metrics, indent=2) + '\n', encoding='utf-8')
    print(json.dumps(metrics))
    return 0 if passed else 2


if __name__ == '__main__':
    raise SystemExit(main())
