import asyncio
import json
import os
import secrets
from queue import Queue
from threading import Event

WINDOW_BYTES = 1024


class PCMWindows:
    def __init__(self):
        self.pending = bytearray()

    def feed(self, data):
        if len(data) % 2:
            raise ValueError("PCM contains an incomplete sample")
        self.pending.extend(data)
        while len(self.pending) >= WINDOW_BYTES:
            window = bytes(self.pending[:WINDOW_BYTES])
            del self.pending[:WINDOW_BYTES]
            yield window


class Connection:
    def __init__(self):
        from speech_to_speech.pipeline.speculative_turns import SpeculativeTurnTracker
        from speech_to_speech.VAD.vad_handler import VADHandler

        listening = Event()
        listening.set()
        self.events = Queue()
        self.handler = VADHandler(
            Event(), Queue(), Queue(),
            setup_args=(listening, SpeculativeTurnTracker()),
            setup_kwargs=dict(
                smart_turn=False, min_silence_ms=640, min_speech_ms=224,
                max_speech_ms=30_000, speculative_reopen_ms=0,
                unanswered_reopen_ms=0, text_output_queue=self.events,
            ),
        )
        self.windows = PCMWindows()

    def feed(self, data):
        import numpy as np
        from speech_to_speech.pipeline.events import SpeechStartedEvent, SpeechStoppedEvent

        messages = []
        for window in self.windows.feed(data):
            outputs = list(self.handler.process(window))
            stopped = None
            while not self.events.empty():
                event = self.events.get_nowait()
                if isinstance(event, SpeechStartedEvent):
                    messages.append(json.dumps({
                        "type": "speech_started", "turn_id": event.turn_id,
                    }))
                elif isinstance(event, SpeechStoppedEvent):
                    stopped = event
                    if event.discarded:
                        messages.append(json.dumps({"type": "speech_discarded"}))
            for result in outputs:
                if result.mode != "final" or stopped is None or stopped.discarded:
                    continue
                audio = np.clip(result.audio * 32768, -32768, 32767).astype("<i2")
                messages.extend([
                    json.dumps({
                        "type": "speech_finalized", "turn_id": result.turn_id,
                        "revision": result.turn_revision, "samples": len(audio),
                    }),
                    audio.tobytes(),
                ])
        return messages


def create_app():
    from fastapi import FastAPI, WebSocket, WebSocketDisconnect

    token = os.environ["VOICE_MASTER_VAD_TOKEN"]
    if not token:
        raise ValueError("VOICE_MASTER_VAD_TOKEN must be nonempty")
    app = FastAPI()
    capacity = asyncio.Semaphore(4)

    @app.websocket("/vad/v1/realtime")
    async def realtime(socket: WebSocket):
        supplied = socket.headers.get("authorization", "").encode()
        if not secrets.compare_digest(supplied, f"Bearer {token}".encode()):
            await socket.close(code=1008)
            return
        if capacity.locked():
            await socket.close(code=1013)
            return
        async with capacity:
            await socket.accept()
            try:
                connection = await asyncio.to_thread(Connection)
                await socket.send_json({"type": "ready", "sample_rate": 16000,
                                        "channels": 1, "format": "pcm_s16le"})
                while True:
                    data = await asyncio.wait_for(socket.receive_bytes(), timeout=90)
                    if not 0 < len(data) <= 6400:
                        raise ValueError("Invalid PCM frame size")
                    for message in await asyncio.to_thread(connection.feed, data):
                        if isinstance(message, str):
                            await socket.send_text(message)
                        else:
                            await socket.send_bytes(message)
            except WebSocketDisconnect:
                pass
            except (ValueError, KeyError, TimeoutError):
                await socket.send_json({"type": "error", "message": "Invalid or idle PCM stream"})
                await socket.close(code=1008)
    return app
