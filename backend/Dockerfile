# Образ сервера «Відбій». Підходить для будь-якого хостингу, що запускає контейнери.
FROM python:3.13-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PORT=8000

WORKDIR /srv

COPY pyproject.toml README.md ./
COPY tryvoga_backend ./tryvoga_backend
RUN pip install .

# Сервер не потребує прав адміністратора й нічого не пише на диск.
RUN useradd --system --no-create-home chutky
USER chutky

EXPOSE 8000

# Хостинг передає номер порту в змінній PORT.
CMD ["sh", "-c", "exec uvicorn tryvoga_backend.main:app --host 0.0.0.0 --port \"$PORT\""]
