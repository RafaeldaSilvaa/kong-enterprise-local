.PHONY: up down logs clean examples

up:
	docker compose up -d

down:
	docker compose down

logs:
	docker compose logs -f

clean:
	docker compose down -v --remove-orphans
	rm -rf ./prometheus/data ./grafana/data

examples:
	chmod +x examples/requests.sh && ./examples/requests.sh
