# syntax=docker/dockerfile:1
# Phoenix-приложение (Elixir release) с физикой в Rust (Rustler NIF).
# Контекст сборки: КОРЕНЬ репозитория (нужны crates/ и Cargo.toml); compose задаёт
# dockerfile: phoenix_app/Dockerfile.
# Требуется BuildKit (RUN --mount=type=cache). Рядом с корнем репозитория нужен .dockerignore
# (**/target, **/_build, **/deps, **/node_modules, .git), иначе контекст огромный и кэш сбрасывается.
# Предполагается, что в проекте выполнен `mix phx.gen.release`
# (создаёт rel/overlays/bin/server и bin/migrate).

ARG ELIXIR_VERSION=1.20.5
ARG OTP_VERSION=29
ARG BUN_VERSION=1.5
# Имя OTP-приложения из mix.exs (app: :phoenix_app)
ARG APP_NAME=phoenix_app
ARG RUST_VERSION=1.100.1

ARG BUILDER_IMAGE=elixir:${ELIXIR_VERSION}-otp-${OTP_VERSION}-slim
# Рантайму Elixir не нужен: ERTS входит в release. Суита Debian должна совпадать
# с суитой билдера (иначе разойдутся glibc и OpenSSL).
ARG RUNNER_IMAGE=debian:trixie-slim

FROM oven/bun:${BUN_VERSION} AS bun

# ---------- Сборка ----------
FROM ${BUILDER_IMAGE} AS builder

ENV MIX_ENV=prod

RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential git curl ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# Rust нужен только на этапе сборки: готовая .so попадает в release (priv/native),
# в рантайме Rust не требуется. Собирается на glibc этого же образа, как и рантайм.
ARG RUST_VERSION
ENV RUSTUP_HOME=/usr/local/rustup CARGO_HOME=/usr/local/cargo PATH=/usr/local/cargo/bin:$PATH
RUN curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal --default-toolchain ${RUST_VERSION} \
    && rustup target add wasm32-unknown-unknown

# Bun нужен только если assets.deploy вызывает его для сборки TypeScript
COPY --from=bun /usr/local/bin/bun /usr/local/bin/bun

# ---- 1. Rust: инструмент для Wasm и модуль предсказания ----
WORKDIR /repo

# wasm-bindgen-cli той же версии, что в Cargo.lock. Слой зависит только от Cargo.lock,
# а не от кода приложения. Кэш реестра cargo переживает пересборки.
COPY Cargo.lock ./
RUN --mount=type=cache,target=/usr/local/cargo/registry,sharing=locked \
    --mount=type=cache,target=/usr/local/cargo/git,sharing=locked \
    WB_VERSION="$(grep -A1 '^name = "wasm-bindgen"$' /repo/Cargo.lock | sed -n 's/^version = "\(.*\)"$/\1/p')" \
    && test -n "$WB_VERSION" \
    && cargo install wasm-bindgen-cli --version "$WB_VERSION" --locked

# Раскладка как в репозитории: Rustler ищет крейт по пути ../crates/physics-nif
COPY Cargo.toml build_predictor.sh ./
COPY crates crates

# Модуль предсказания для браузера (Wasm ~80 КБ) кладётся в priv/static/wasm и попадает
# в release вместе со статикой. Каталог target вынесен в кэш (CARGO_TARGET_DIR), поэтому
# пересборка инкрементальная. Если build_predictor.sh сам задаёт --target-dir, значение
# переменной не сработает: тогда замените путь в скрипте на /cargo-target.
RUN mkdir -p /repo/phoenix_app/priv/static/wasm
RUN --mount=type=cache,target=/usr/local/cargo/registry,sharing=locked \
    --mount=type=cache,target=/usr/local/cargo/git,sharing=locked \
    --mount=type=cache,target=/cargo-target \
    CARGO_TARGET_DIR=/cargo-target /repo/build_predictor.sh

# ---- 2. Elixir-зависимости: слои зависят только от mix.exs / mix.lock / config ----
# Rust-слои стоят выше: они меняются редко, и правка mix.exs / mix.lock их не пересобирает.
# Правка крейтов, наоборот, пересоберёт и deps.
WORKDIR /repo/phoenix_app

RUN mix local.hex --force && mix local.rebar --force

COPY phoenix_app/mix.exs phoenix_app/mix.lock ./
RUN mix deps.get --only prod
RUN mkdir config
COPY phoenix_app/config/config.exs phoenix_app/config/prod.exs config/
RUN mix deps.compile

# ---- 3. Код приложения ----
WORKDIR /repo/phoenix_app

# priv копируется поверх уже собранного priv/static/wasm (файлы объединяются)
COPY phoenix_app/priv priv
COPY phoenix_app/lib lib

# mix compile запускает cargo для NIF (Rustler). Кэшируем реестр крейтов и target-каталог.
# Новые версии Rustler учитывают CARGO_TARGET_DIR (кэш /cargo-target), старые задают свой
# каталог, например _build/<env>/native/<крейт>, поэтому кэшируются оба.
RUN --mount=type=cache,target=/usr/local/cargo/registry,sharing=locked \
    --mount=type=cache,target=/usr/local/cargo/git,sharing=locked \
    --mount=type=cache,target=/cargo-target \
    --mount=type=cache,target=/repo/phoenix_app/_build/prod/native \
    CARGO_TARGET_DIR=/cargo-target mix compile

# Phoenix 1.8: сначала compile, затем assets.deploy (colocated hooks генерируются при компиляции)
COPY phoenix_app/assets assets
RUN mix assets.deploy

# runtime.exs и конфигурация релиза меняются часто, поэтому копируются поздно
COPY phoenix_app/config/runtime.exs config/
COPY phoenix_app/rel rel
RUN mix release

# ---------- Рантайм ----------
FROM ${RUNNER_IMAGE} AS runner
ARG APP_NAME

RUN apt-get update \
    && apt-get install -y --no-install-recommends libstdc++6 openssl libncurses6 ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --system --uid 10001 --home-dir /app app

ENV LANG=C.UTF-8 \
    MIX_ENV=prod

WORKDIR /app

COPY --from=builder --chown=app:app /repo/phoenix_app/_build/prod/rel/${APP_NAME} ./

USER app

EXPOSE 4000

# Миграции, затем запуск сервера (bin/server выставляет PHX_SERVER=true)
CMD ["sh", "-c", "/app/bin/migrate && exec /app/bin/server"]
