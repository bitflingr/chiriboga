
PHONY: fetch
fetch:
	echo "fetching images"
	scripts/fetch-images.sh

build: fetch
	echo "building docker image"
	docker-compose build

run: fetch build
	echo "Running server on port :3000"
	docker-compose up -d

halt:
	echo "Halting server"
	docker-compose down
