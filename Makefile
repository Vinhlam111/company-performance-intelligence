.PHONY: setup db etl api web test verify demo
PY = .venv/bin/python

setup:            ## install Python and Node dependencies
	python3 -m venv .venv && .venv/bin/pip install -q -r requirements.txt
	cd frontend && npm ci
db:               ## start PostgreSQL in Docker
	docker compose up -d --wait
etl:              ## create the schema and load the active companies from the SEC
	PYTHONPATH=etl $(PY) -m bi_etl migrate
	PYTHONPATH=etl $(PY) -m bi_etl run
api:              ## http://localhost:8000/docs
	PYTHONPATH=api .venv/bin/uvicorn bi_api.main:app --port 8000
web:              ## http://localhost:5173
	cd frontend && npm run dev
demo:             ## static demo site in frontend/dist-demo, from the loaded database
	$(PY) scripts/export_demo.py
	cd frontend && npm run build:demo
test:
	$(PY) -m pytest -q
verify:           ## compare loaded values with the printed 10-K and 10-Q documents
	$(PY) scripts/verify_against_filings.py 10-K
	$(PY) scripts/verify_against_filings.py 10-Q
	$(PY) scripts/verify_segments.py 10-K
	$(PY) scripts/verify_segments.py 10-Q
