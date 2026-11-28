# luawk: Lua with braces. Any Lua from 5.1 up will do: make LUA=luajit test
SHELL := bash
.SILENT:
LUA ?= lua
RUN  = $(LUA) luawk.lua

help: ## show this help
	grep -E '^[a-z]+:.*##' Makefile | sed 's/:.*## /\t/'

test: ## run all tests (non-zero exit on any FAIL)
	$(RUN) eg/test.lwk && $(RUN) eg/enuf_test.lwk && $(RUN) eg/hello.lwk

demo: ## grow a forest on data/diabetes.csv, print its auc
	$(RUN) eg/enuf_demo.lwk

docs: ## README.md -> docs/index.html, using md.lwk
	$(RUN) md.lwk README.md > docs/index.html

time: ## time the enuf demo (compare: time python3 demo.py in timm/enuf)
	time $(RUN) eg/enuf_demo.lwk

.PHONY: help test demo docs time
