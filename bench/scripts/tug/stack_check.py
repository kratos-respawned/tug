"""Checks every service of bench/compose/stack from the Mac on localhost.

Usage: bench/tmp/venv/bin/python bench/scripts/tug/stack_check.py   (needs kafka-python in that venv)
"""
import base64
import socket
import struct
import time
import urllib.request
import uuid

from kafka import KafkaConsumer, KafkaProducer


def postgres(port):
    body = struct.pack("!i", 196608) + b"user\0postgres\0database\0postgres\0\0"
    with socket.create_connection(("127.0.0.1", port), timeout=5) as s:
        s.sendall(struct.pack("!i", len(body) + 4) + body)
        reply = s.recv(64)
    return f"postgres answered message type {reply[:1]!r} (R = authentication request)"


def redis(port):
    with socket.create_connection(("127.0.0.1", port), timeout=5) as s:
        s.sendall(b"PING\r\n")
        return f"redis PING -> {s.recv(64).strip().decode()}"


def amqp(port):
    with socket.create_connection(("127.0.0.1", port), timeout=5) as s:
        s.sendall(b"AMQP\x00\x00\x09\x01")
        frame = s.recv(4096)
    return f"rabbitmq AMQP answered with frame type {frame[0]} (1 = method, connection.start)"


def http(url, user=None):
    request = urllib.request.Request(url)
    if user:
        request.add_header("Authorization", "Basic " + base64.b64encode(user.encode()).decode())
    with urllib.request.urlopen(request, timeout=10) as response:
        return f"{url} -> HTTP {response.status}"


def kafka(port):
    topic = f"tugbench-{uuid.uuid4().hex[:8]}"
    producer = KafkaProducer(bootstrap_servers=f"localhost:{port}")
    producer.send(topic, b"hello from the Mac").get(timeout=30)
    producer.close()
    consumer = KafkaConsumer(topic, bootstrap_servers=f"localhost:{port}", auto_offset_reset="earliest",
                             consumer_timeout_ms=20000)
    received = [message.value for message in consumer]
    consumer.close()
    return f"kafka produce and consume on {topic}: {received}"


def retry(check, *arguments, attempts=60):
    for attempt in range(attempts):
        try:
            return check(*arguments)
        except Exception as error:
            last = error
            time.sleep(2)
    return f"FAILED {check.__name__}: {last}"


print(retry(postgres, 25432))
print(retry(redis, 26379))
print(retry(amqp, 25672))
print(retry(http, "http://127.0.0.1:25673/api/overview", "pagarbook:pagarbook"))
print(retry(kafka, 29094))
print(retry(http, "http://127.0.0.1:25480/misc/ping"))
print(retry(http, "http://127.0.0.1:26380/"))
