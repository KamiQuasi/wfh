.PHONY: help arch arch-validate arch-format arch-build arch-export-png arch-mcp

ARCH_DIR := architecture
LIKEC4_CLEAN_ENV := env \
	-u OPENAI_API_KEY \
	-u OPENROUTER_API_KEY \
	-u ANTHROPIC_API_KEY \
	-u GEMINI_API_KEY \
	-u OLLAMA_HOST \
	-u MINIMAX_API_KEY

help: ## Show available targets
	@grep -E '^[a-zA-Z0-9_-]+:.*?## ' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'

arch: ## Preview LikeC4 architecture diagrams in browser
	$(LIKEC4_CLEAN_ENV) likec4 start $(ARCH_DIR)

arch-validate: ## Validate LikeC4 syntax, semantics, and diagram layouts
	likec4 validate $(ARCH_DIR)

arch-format: ## Format LikeC4 source files
	likec4 format $(ARCH_DIR)

arch-build: ## Build static LikeC4 site into dist/architecture
	$(LIKEC4_CLEAN_ENV) likec4 build $(ARCH_DIR) -o dist/architecture

arch-export-png: ## Export all LikeC4 views to PNGs in docs/diagrams
	$(LIKEC4_CLEAN_ENV) likec4 export png $(ARCH_DIR) -o docs/diagrams

arch-mcp: ## Start the LikeC4 MCP server (stdio) for AI tooling
	likec4 mcp $(ARCH_DIR)
