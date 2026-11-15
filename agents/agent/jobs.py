"""Job queue: one worker thread runs one job at a time; up to 10 more wait in a FIFO queue."""
import collections
import datetime
import queue
import threading
import uuid

from .runners import JobFailed, JobTimeout, iperf3, ping
from .runners import http as http_runner

REGISTRY = {"ping": ping, "iperf3": iperf3, "http": http_runner}
QUEUE_MAX = 10        # waiting jobs (the running one is not counted)
KEEP_JOBS = 500       # finished jobs kept in memory


class QueueFull(Exception):
    pass


def utc_now():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


class JobManager:
    def __init__(self, agent_name, registry=None):
        self.agent = agent_name
        self.registry = REGISTRY if registry is None else registry
        self.jobs = {}
        self.order = collections.deque()
        self.lock = threading.Lock()
        self.pending = queue.Queue(maxsize=QUEUE_MAX)
        threading.Thread(target=self._worker, daemon=True).start()

    def submit(self, job_type, params):
        """Validate and enqueue. Raises ValueError (400) or QueueFull (429)."""
        runner = self.registry.get(job_type)
        if runner is None:
            raise ValueError(f"unknown job type '{job_type}', expected one of {sorted(self.registry)}")
        params = runner.validate(params)
        job_id = uuid.uuid4().hex[:6]
        job = {"job_id": job_id, "agent": self.agent, "type": job_type, "status": "queued",
               "started_at": None, "finished_at": None, "params": params, "result": None, "error": None}
        with self.lock:
            self.jobs[job_id] = job
            try:
                self.pending.put_nowait(job_id)
            except queue.Full:
                del self.jobs[job_id]
                raise QueueFull()
            self.order.append(job_id)
            while len(self.order) > KEEP_JOBS and self.jobs[self.order[0]]["status"] not in ("queued", "running"):
                del self.jobs[self.order.popleft()]
        return job_id

    def get(self, job_id):
        with self.lock:
            job = self.jobs.get(job_id)
            return dict(job) if job else None

    def _worker(self):
        while True:
            job_id = self.pending.get()
            with self.lock:
                job = self.jobs[job_id]
                job["status"], job["started_at"] = "running", utc_now()
                runner, params = self.registry[job["type"]], dict(job["params"])
            result, error = None, None
            try:
                result, status = runner.run(params), "done"
            except JobTimeout as e:
                status, error = "timeout", str(e)
            except JobFailed as e:
                status, error = "failed", str(e)
            except Exception as e:                    # a bug in a runner must not kill the worker
                status, error = "failed", f"internal error: {e!r}"
            with self.lock:
                job.update(status=status, result=result, error=error, finished_at=utc_now())
