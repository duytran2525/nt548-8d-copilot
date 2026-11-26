import json
import os
from pathlib import Path

from flask import Flask, jsonify, request
import joblib


artifacts = Path(os.environ.get('MODEL_ARTIFACTS', '/app/artifacts'))
metrics = json.loads((artifacts / 'metrics.json').read_text(encoding='utf-8'))
if not metrics.get('passed'):
    raise RuntimeError('Model failed the release threshold')
model = joblib.load(artifacts / 'model.joblib')

app = Flask(__name__)
app.config['MAX_CONTENT_LENGTH'] = 8192


@app.get('/health')
def health():
    return jsonify(status='ok', modelVersion=metrics['model_version'])


@app.post('/predict')
def predict():
    payload = request.get_json(silent=True)
    description = payload.get('description') if isinstance(payload, dict) else None
    if not isinstance(description, str) or not 1 <= len(description.strip()) <= 1000:
        return jsonify(error='description must contain 1 to 1000 characters'), 400
    probabilities = model.predict_proba([description.strip()])[0]
    position = int(probabilities.argmax())
    return jsonify(
        group=str(model.classes_[position]),
        confidence=round(float(probabilities[position]), 4),
        modelVersion=metrics['model_version'],
    )
