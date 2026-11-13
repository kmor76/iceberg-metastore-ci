# PyIceberg integration test image.
# Runs pytest against a running Iceberg REST metastore (see docker-compose.test.yml).
FROM python:3.12-slim

WORKDIR /tests

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY . /tests

ENTRYPOINT ["pytest"]
CMD ["-v", "tests/"]