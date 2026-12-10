from functools import cache
import os
from pathlib import Path

import psycopg
from fastapi import HTTPException
from psycopg.rows import dict_row

SQL_ROOT = Path(__file__).resolve().parents[1] / "sql" / "web"


@cache
def load_sql(name: str) -> str:
    return (SQL_ROOT / f"{name}.sql").read_text(encoding="utf-8")


def open_connection(*, audit: bool = False):
    setting = "MTAP_WEB_AUDIT_DSN" if audit else "MTAP_WEB_DATABASE_DSN"
    dsn = os.environ.get(setting)
    if not dsn:
        message = "审计数据库连接尚未配置" if audit else "管理端数据库尚未配置"
        raise HTTPException(503, message)
    return psycopg.connect(dsn, row_factory=dict_row, connect_timeout=5)


def fetch_all_pages(connection, statement, **params):
    records = []
    while True:
        batch = connection.execute(statement, {**params, "limit": 1000, "offset": len(records)}).fetchall()
        records.extend(batch)
        if len(batch) < 1000:
            return records


def execute_operation(connection, statement, params):
    if connection.execute(statement, params).fetchone() is None:
        raise HTTPException(404, "操作对象不存在")


def require_record(records, key, value, message):
    for record in records:
        if record[key] == value:
            return record
    raise HTTPException(404, message)
