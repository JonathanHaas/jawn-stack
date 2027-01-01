FROM python:3.15.3-alpine3.25
RUN apk add --no-cache curl tzdata
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
WORKDIR /app
COPY app/ /app/
CMD ["python", "jobs.py"]
