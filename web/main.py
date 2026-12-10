from pathlib import Path

from fastapi import FastAPI
from fastapi.staticfiles import StaticFiles

from web.features.iot.workspace import events
from web.http.dispatcher import dispatch

app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
app.mount("/static", StaticFiles(directory=Path(__file__).with_name("static")), name="static")
app.add_api_route("/app", dispatch, methods=["GET", "POST"])
app.add_api_route("/app/iot/events", events, methods=["GET"])
