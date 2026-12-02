FROM python:3.12.8-slim-bookworm

WORKDIR /app

RUN pip install --no-cache-dir -i https://pypi.tuna.tsinghua.edu.cn/simple \
    fastapi==0.115.6 \
    uvicorn==0.34.0 \
    boto3==1.36.0 \
    pyyaml==6.0.2

COPY app.py .
COPY static/ ./static/

EXPOSE 18200

CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "18200"]
