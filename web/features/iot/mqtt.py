import json
import logging
import math
import os
import time
from datetime import datetime

import psycopg
from psycopg.types.json import Jsonb

from web.db import load_sql

logger = logging.getLogger(__name__)
MAX_PAYLOAD_BYTES = 16_384
MQTT_TOPIC = "mtap/iot/telemetry"


def parse_message(payload):
    if len(payload) > MAX_PAYLOAD_BYTES:
        raise ValueError("Payload is too large")
    message = json.loads(payload.decode("utf-8"))
    if not isinstance(message, dict):
        raise ValueError("Expected a JSON object")
    key, value, timestamp = message.get("key"), message.get("value"), message.get("timestamp")
    if not isinstance(key, str) or not key.strip() or len(key) > 256 or "\0" in key:
        raise ValueError("Invalid point key")
    if type(value) not in (str, bool, int, float):
        raise ValueError("Expected a scalar value")
    if type(value) in (int, float) and not math.isfinite(value):
        raise ValueError("Value must be finite")
    if timestamp is not None:
        if not isinstance(timestamp, str) or len(timestamp) > 40:
            raise ValueError("Expected an ISO 8601 timestamp with an offset")
        timestamp = datetime.fromisoformat(timestamp)
        if timestamp.utcoffset() is None:
            raise ValueError("Timestamp must include an offset")
    return key, value, timestamp


def store_message(dsn, payload):
    key, value, observed_at = parse_message(payload)
    with psycopg.connect(dsn, connect_timeout=5) as connection:
        return connection.execute(load_sql("iot/report"), {
            "key": key, "value": Jsonb(value), "observed_at": observed_at,
        }).fetchone()[0]


def run():
    from paho.mqtt import client as mqtt

    host = os.environ["MTAP_MQTT_HOST"]
    dsn = os.environ["MTAP_IOT_INGEST_DSN"]
    tls = os.environ.get("MTAP_MQTT_TLS") == "1"
    port = int(os.environ.get("MTAP_MQTT_PORT", "8883" if tls else "1883"))
    topic = os.environ.get("MTAP_MQTT_TOPIC", MQTT_TOPIC)
    username = os.environ.get("MTAP_MQTT_USERNAME")
    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2,
                         client_id=os.environ.get("MTAP_MQTT_CLIENT_ID", "mtap-iot-ingest"),
                         clean_session=False, manual_ack=True)
    if username:
        client.username_pw_set(username, os.environ.get("MTAP_MQTT_PASSWORD"))
    if tls:
        client.tls_set(ca_certs=os.environ.get("MTAP_MQTT_CA_FILE"))

    def on_connect(connection, _userdata, _flags, reason_code, _properties):
        if reason_code.is_failure:
            logger.warning("MQTT connection refused: %s", reason_code)
        else:
            connection.subscribe(topic, qos=1)

    def on_subscribe(connection, _userdata, _message_id, reasons, _properties):
        if any(reason.is_failure for reason in reasons):
            logger.warning("Broker rejected telemetry subscription")
            connection.disconnect()
        else:
            logger.info("MQTT telemetry subscription active")

    def on_message(connection, _userdata, message):
        try:
            result = store_message(dsn, message.payload)
            if result in ("unavailable", "invalid_type"):
                logger.warning("MQTT value was ignored: %s", result)
        except (ValueError, OverflowError, psycopg.DataError):
            logger.warning("Malformed MQTT value was ignored")
        except psycopg.Error as exc:
            logger.warning("Database write failed (SQLSTATE %s); reconnecting without acknowledgement", exc.sqlstate)
            connection.disconnect()
            return
        if message.qos:
            connection.ack(message.mid, message.qos)

    client.on_connect = on_connect
    client.on_subscribe = on_subscribe
    client.on_message = on_message
    try:
        while True:
            client.connect_async(host, port, keepalive=60)
            client.loop_forever(retry_first_connection=True)
            time.sleep(2)
    except KeyboardInterrupt:
        client.disconnect()


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    try:
        run()
    except KeyError as exc:
        raise SystemExit(f"Missing environment variable: {exc.args[0]}") from exc
