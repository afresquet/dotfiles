import threading
import traceback
from github_api import log


class Queue:
    """Coalesce duplicate jobs and allow one pending rerun per active item."""

    def __init__(self, workers, run_job):
        self.run_job = run_job
        self.cv = threading.Condition()
        self.pending = {}
        self.running = set()
        for _ in range(workers):
            threading.Thread(target=self.loop, daemon=True).start()

    def put(self, repo, installation, number, force=False, rebase=False):
        with self.cv:
            key = (repo, number)
            prev = self.pending.get(key)
            # Coalesce label events during a run to avoid repeating the same work.
            force = force and key not in self.running
            self.pending[key] = (installation, force or (prev is not None and prev[1]), rebase or (prev is not None and prev[2]))
            self.cv.notify()

    def loop(self):
        while True:
            with self.cv:
                while not (ready := [k for k in self.pending if k not in self.running]):
                    self.cv.wait()
                key = ready[0]
                installation, force, rebase = self.pending.pop(key)
                self.running.add(key)
            try:
                self.run_job(key[0], installation, key[1], force, rebase)
            except Exception:
                log(f"{key[0]}#{key[1]}: {traceback.format_exc()}")
            finally:
                with self.cv:
                    self.running.discard(key)
                    self.cv.notify_all()
