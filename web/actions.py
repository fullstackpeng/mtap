from collections.abc import Callable
from dataclasses import dataclass, field

from psycopg import Connection
from pydantic import BaseModel


@dataclass
class FormValues:
    options: dict[str, list[tuple[object, str]]] = field(default_factory=dict)
    defaults: dict[str, object] = field(default_factory=dict)
    context: dict[str, object] = field(default_factory=dict)


@dataclass(frozen=True)
class Operation:
    page: str
    label: str
    fields: tuple[str, ...]
    confirm: bool = False
    subject: str | None = None
    prepare: Callable[[Connection, dict, dict], FormValues] | None = None


@dataclass(frozen=True)
class ReadAction:
    schema: type[BaseModel]
    handler: Callable[[Connection, BaseModel], dict]
    template: str
    return_fields: tuple[str, ...] = ()
    audit: bool = False


@dataclass(frozen=True)
class WriteAction:
    schema: type[BaseModel]
    handler: Callable[[Connection, BaseModel], dict]
    return_action: str
    form: Operation | None = None
    reauthenticate: Callable[[BaseModel, str], bool] | None = None


@dataclass(frozen=True)
class DetailResult:
    parent_action: str
    parent_params: dict
    context: dict


@dataclass(frozen=True)
class DetailAction:
    schema: type[BaseModel]
    handler: Callable[[Connection, BaseModel], DetailResult]
    audit: bool = False
