# syntax=docker/dockerfile:1.7
FROM python:3.12.16-slim-trixie AS build
WORKDIR /src
COPY app.py .
RUN python -m py_compile app.py

FROM python:3.12.16-slim-trixie
LABEL org.opencontainers.image.title="ib-gitops-ntfy-bridge" \
      org.opencontainers.image.source="https://github.com/israelb014/ib-gitops" \
      org.opencontainers.image.licenses="MIT"
RUN groupadd --system --gid 10001 app \
 && useradd --system --uid 10001 --gid app --no-create-home --shell /usr/sbin/nologin app
WORKDIR /app
COPY --from=build /src/app.py .
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 PORT=8080
USER 10001:10001
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=3s CMD ["python", "-c", "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8080/healthz', timeout=2).status == 200 else 1)"]
CMD ["python", "app.py"]
