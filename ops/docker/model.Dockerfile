FROM python:3.12-slim AS train
WORKDIR /app
COPY ops/ml/requirements.txt ./requirements.txt
RUN python -m venv /opt/model-env && /opt/model-env/bin/pip install --no-cache-dir -r requirements.txt
COPY ops/ml/train.py ./train.py
COPY ops/ml/data ./data
RUN /opt/model-env/bin/python train.py --output artifacts

FROM python:3.12-slim
WORKDIR /app
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
COPY --from=train /opt/model-env /opt/model-env
COPY --from=train /app/artifacts ./artifacts
COPY --from=train /app/train.py ./train.py
COPY --from=train /app/data ./data
COPY ops/ml/service.py ops/ml/verify_artifacts.py ./
USER 10001:10001
EXPOSE 8000
CMD ["/opt/model-env/bin/gunicorn", "--bind", "0.0.0.0:8000", "--workers", "1", "service:app"]
