FROM ruby:4.0.10-slim-trixie

RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential curl ffmpeg libgomp1 libsqlite3-dev poppler-utils util-linux \
    tesseract-ocr tesseract-ocr-deu tesseract-ocr-eng tesseract-ocr-fra \
    tesseract-ocr-ita tesseract-ocr-por tesseract-ocr-spa \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY Gemfile Gemfile.lock ./
RUN bundle install
COPY . .
RUN mkdir -p tmp log models && chmod 1777 tmp log
