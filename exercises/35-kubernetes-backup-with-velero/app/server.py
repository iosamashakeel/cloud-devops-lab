"""Demo app for the Velero backup exercise.

A tiny notes API that persists its data to a file on the mounted PVC.
The whole point of the exercise is that this file survives a
delete-the-namespace disaster via a Velero restore.
"""

import json
import os
from datetime import datetime, timezone

from flask import Flask, jsonify, request

app = Flask(__name__)

DATA_FILE = os.environ.get("NOTES_FILE", "/data/notes.json")
VERSION = os.environ.get("APP_VERSION", "v1")


def load_notes():
    try:
        with open(DATA_FILE, encoding="utf-8") as fh:
            return json.load(fh)
    except (FileNotFoundError, json.JSONDecodeError):
        return []


def save_notes(notes):
    os.makedirs(os.path.dirname(DATA_FILE), exist_ok=True)
    tmp = DATA_FILE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(notes, fh, indent=2)
    os.replace(tmp, DATA_FILE)


@app.get("/")
def index():
    return jsonify(
        {
            "app": "backup-demo",
            "version": VERSION,
            "notes": len(load_notes()),
        }
    )


@app.get("/notes")
def list_notes():
    return jsonify(load_notes())


@app.post("/notes")
def add_note():
    payload = request.get_json(silent=True) or {}
    text = (payload.get("text") or "").strip()
    if not text:
        return jsonify({"error": "text is required"}), 400
    notes = load_notes()
    notes.append(
        {
            "id": len(notes) + 1,
            "text": text,
            "created_at": datetime.now(timezone.utc).isoformat(),
        }
    )
    save_notes(notes)
    return jsonify(notes[-1]), 201


@app.delete("/notes/<int:note_id>")
def delete_note(note_id):
    notes = [n for n in load_notes() if n["id"] != note_id]
    save_notes(notes)
    return jsonify({"deleted": note_id, "remaining": len(notes)})


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)
