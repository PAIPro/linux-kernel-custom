# Point d'entrée mince : chaque cible appelle un script ou un outil.
# Une cible documentée porte un commentaire `## ...` sur sa ligne.

VARIANT ?= gcc-host-base
export VARIANT

# `CC` est une variable prédéfinie de make (valeur par défaut `cc`) : on ne s'y fie pas. La cible
# `compare` lit COMPILER (défaut gcc) ; `make compare CC=clang` reste accepté parce que seule une
# valeur passée sur la ligne de commande est reprise (un CC exporté par l'environnement est ignoré).
COMPILER ?= gcc
COMPARE_CC = $(if $(filter command line,$(origin CC)),$(CC),$(COMPILER))

.DEFAULT_GOAL := help

.PHONY: help doctor test docs fetch verify config build menuconfig busybox initramfs run boot-test gdb report toolchains verify-repro compare debian-image run-debian

help: ## Affiche cette aide
	@echo "Variante courante : VARIANT=$(VARIANT)  (<compilateur>-<origine>-<profil>)"
	@echo "Premier passage : doctor -> fetch -> verify -> build -> busybox -> initramfs -> boot-test"
	@echo "(docs/tutoriels/01-premier-demarrage.md, étape 0 : confirmer les empreintes de keys/fingerprints.txt)"
	@echo
	@grep -hE '^[a-zA-Z0-9_-]+:.*## ' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*## "} {printf "  make %-10s %s\n", $$1, $$2}'

doctor: ## Vérifie les pré-requis de l'hôte (DOCTOR_GROUPS="clang debug …" pour rendre des groupes requis) ; commencez par là
	scripts/doctor.sh $(DOCTOR_GROUPS)

test: ## Lance les tests bats
	bats tests/

docs: ## Construit la documentation (mkdocs, mode strict)
	mkdocs build --strict

fetch: ## Clone ou met à jour stable.git (KSRC)
	scripts/fetch-sources.sh

verify: ## Vérifie la signature du tag figé (KERNEL_VERSION)
	scripts/verify-sources.sh

config: ## Génère le .config de VARIANT depuis les fragments
	scripts/configure.sh $(VARIANT)

build: ## Vérifie les sources puis compile VARIANT (build/<variante>/)
	scripts/build.sh $(VARIANT)

busybox: ## Télécharge, vérifie et compile BusyBox statique (build/busybox/busybox)
	scripts/busybox.sh

initramfs: ## Assemble build/initramfs.cpio.gz autour de BusyBox
	scripts/initramfs.sh

run: ## Lance VARIANT dans QEMU (MODE=--interactive pour un shell, MODE=--gdb pour gdb)
	scripts/run-vm.sh $(VARIANT) $(MODE)

boot-test: ## Démarre VARIANT sans interaction et cherche le marqueur PAIPRO-BOOT-OK
	scripts/boot-test.sh $(VARIANT)

toolchains: ## Télécharge et vérifie les toolchains kernel.org (TOOLCHAIN=gcc|llvm, défaut : les deux)
	scripts/fetch-toolchains.sh $(TOOLCHAIN)

debian-image: ## Télécharge l'image Debian nocloud, vérifie sa somme, crée build/debian.qcow2 (REFRESH=--refresh pour la recréer)
	scripts/debian-image.sh $(REFRESH)

run-debian: ## Démarre VARIANT sur l'image Debian (build/debian.qcow2, partition racine DEBIAN_ROOT, défaut /dev/vda1) ; MODE=--gdb se combine
	scripts/run-vm.sh $(VARIANT) --debian $(MODE)

gdb: ## Lance gdb sur build/<variante>/vmlinux et se connecte à la VM (après make run MODE=--gdb)
	scripts/gdb.sh $(VARIANT)

report: ## Rapport kernel-hardening-checker de VARIANT (docs/rapports/<variante>.txt)
	scripts/hardening-report.sh $(VARIANT)

verify-repro: ## Double build de VARIANT dans build/<variante>-repro-{a,b} et comparaison SHA-256
	scripts/verify-repro.sh $(VARIANT)

compare: ## Compare <cc>-korg-hardened et <cc>-host-hardened (COMPILER=gcc|clang ou CC=…) -> docs/rapports/compare-<cc>.md
	scripts/compare-toolchains.sh $(COMPARE_CC)

menuconfig: SHELL := /bin/bash
menuconfig: ## Ouvre menuconfig sur la config de VARIANT (éphémère : écrasé par make build)
	@set -euo pipefail; source scripts/lib/common.sh && variant_parse $(VARIANT) && ksrc_require_tag && BUILD_DIR="$$BUILD_ROOT/$(VARIANT)" && export BUILD_DIR && kmake menuconfig
