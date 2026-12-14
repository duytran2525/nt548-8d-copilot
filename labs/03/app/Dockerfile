FROM python:3.12-slim
WORKDIR /srv
RUN pip install --no-cache-dir prometheus-client==0.22.1 aiosmtpd==1.4.6
COPY *.py ./
USER 10001:10001
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
CMD ["python", "service.py"]
