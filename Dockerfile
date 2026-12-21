##### UV

# Declared as a stage so Dependabot can detect and update the uv image.
FROM ghcr.io/astral-sh/uv:0.13.8@sha256:5cc1805e2426484abca4ad46ea783bab281fdb225fd82d8ce6d66a81254bac85 AS uv

##### BUILD PYTHON

FROM docker.io/library/ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391 AS build-python

SHELL ["/bin/bash", "-e", "-u", "-o", "pipefail", "-c", "-x"]

ENV DEBIAN_FRONTEND=noninteractive

RUN <<EOF
apt-get update --quiet --yes
apt-get install --quiet --yes \
    --no-install-recommends \
    python3.12-dev \
    ca-certificates
EOF

# Install uv
COPY --from=uv /uv /usr/local/bin/uv

# - Silence uv complaining about not being able to use hard links,
# - tell uv to byte-compile packages for faster application startups,
# - prevent uv from accidentally downloading isolated Python builds,
# - pick the Python interpreter,
# - and finally declare `/app` as the target for `uv sync`.
ENV UV_LINK_MODE=copy \
    UV_COMPILE_BYTECODE=1 \
    UV_PYTHON_DOWNLOADS=never \
    UV_PYTHON=/usr/bin/python3.12 \
    UV_PROJECT_ENVIRONMENT=/app

# Synchronize DEPENDENCIES without the application itself.
# This layer is cached until uv.lock or pyproject.toml change
RUN --mount=type=cache,target=/root/.cache \
    --mount=type=bind,source=uv.lock,target=uv.lock \
    --mount=type=bind,source=pyproject.toml,target=pyproject.toml \
    uv sync \
        --locked \
        --no-dev \
        --no-install-project

##### BUILD NODE

FROM docker.io/library/node:26.12.1 AS build-node

WORKDIR /build

COPY package.json package-lock.json ./
COPY /scss/ ./scss/

RUN <<EOF
npm install

npm run css
EOF

##### FINAL

FROM docker.io/library/ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391 AS runtime

LABEL org.opencontainers.image.vendor="Ministry of Justice" \
      org.opencontainers.image.authors="Analytical Platform (analytical-platform@digital.justice.gov.uk)" \
      org.opencontainers.image.title="Dashboard Service" \
      org.opencontainers.image.description="Dashboard Service image for Analytical Platform" \
      org.opencontainers.image.url="https://github.com/ministryofjustice/analytical-platform-dashboard-service"

SHELL ["sh", "-exc"]

# Add the application virtualenv to search path.
ENV PATH=/app/bin:$PATH

# Don't run your app as root.

ENV CONTAINER_USER="analyticalplatform" \
    CONTAINER_UID="10001" \
    CONTAINER_GROUP="analyticalplatform" \
    CONTAINER_GID="10001" \
    DEBIAN_FRONTEND="noninteractive" \
    APP_ROOT="/app"


RUN <<EOF
#!/usr/bin/env bash
userdel --remove --force ubuntu

groupadd \
    --gid ${CONTAINER_GID} \
    ${CONTAINER_GROUP}

useradd \
    --uid ${CONTAINER_UID} \
    --gid ${CONTAINER_GROUP} \
    --create-home \
    --shell /bin/bash \
    ${CONTAINER_USER}
EOF


# See <https://hynek.me/articles/docker-signals/>.
STOPSIGNAL SIGINT

RUN <<EOF
#!/usr/bin/env bash
apt-get update --quiet --yes
apt-get install --quiet --yes \
    --no-install-recommends \
    python3.12 \
    apt=2.8.4ubuntu0.1 \
    libapt-pkg6.0t64=2.8.4ubuntu0.1 \
    libc6=2.39-0ubuntu8.13 \
    libc-bin=2.39-0ubuntu8.13 \
    libncursesw6=6.4+20240113-1ubuntu2.2 \
    libtinfo6=6.4+20240113-1ubuntu2.2 \
    ncurses-base=6.4+20240113-1ubuntu2.2 \
    ncurses-bin=6.4+20240113-1ubuntu2.2 \
    gzip=1.12-1ubuntu3.2 \
    perl-base=5.38.2-3.2ubuntu0.9 \
    login=1:4.13+dfsg1-4ubuntu3.4 \
    passwd=1:4.13+dfsg1-4ubuntu3.4 \
    libattr1=1:2.5.2-1ubuntu0.1 \
    bsdutils=1:2.39.3-9ubuntu6.7 \
    libblkid1=2.39.3-9ubuntu6.7 \
    libmount1=2.39.3-9ubuntu6.7 \
    libsmartcols1=2.39.3-9ubuntu6.7 \
    libuuid1=2.39.3-9ubuntu6.7 \
    mount=2.39.3-9ubuntu6.7 \
    util-linux=2.39.3-9ubuntu6.7 \
    gcc-14-base=14.2.0-4ubuntu2~24.04.2 \
    libgcc-s1=14.2.0-4ubuntu2~24.04.2 \
    libstdc++6=14.2.0-4ubuntu2~24.04.2 \
    ca-certificates
apt-get clean --yes
rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*
EOF

COPY docker-entrypoint.sh /

# Copy the pre-built `/app` directory to the runtime container
# and change the ownership to user app and group app in one step.
COPY --from=build-python --chown=${CONTAINER_USER}:${CONTAINER_GROUP} ${APP_ROOT} ${APP_ROOT}

# Copy compiled assets
COPY --from=build-node --chown=${CONTAINER_USER}:${CONTAINER_GROUP} /build/static/assets/css/app.css ${APP_ROOT}/static/assets/css/app.css
COPY --from=build-node --chown=${CONTAINER_USER}:${CONTAINER_GROUP} /build/node_modules/govuk-frontend/dist/govuk/assets/fonts/. ${APP_ROOT}/static/assets/fonts
COPY --from=build-node --chown=${CONTAINER_USER}:${CONTAINER_GROUP} /build/node_modules/govuk-frontend/dist/govuk/assets/images/. ${APP_ROOT}/static/assets/images
COPY --from=build-node --chown=${CONTAINER_USER}:${CONTAINER_GROUP} /build/node_modules/govuk-frontend/dist/govuk/govuk-frontend.min.js ${APP_ROOT}/static/assets/js/govuk-frontend.min.js
COPY --from=build-node --chown=${CONTAINER_USER}:${CONTAINER_GROUP} /build/node_modules/@x-govuk/govuk-prototype-components/dist/govuk-prototype-components.min.js ${APP_ROOT}/static/assets/js/govuk-prototype-components.min.js
COPY --from=build-node --chown=${CONTAINER_USER}:${CONTAINER_GROUP} /build/node_modules/@x-govuk/govuk-prototype-components/dist/govuk-prototype-components.min.js.map ${APP_ROOT}/static/assets/js/govuk-prototype-components.min.js.map
COPY --from=build-node --chown=${CONTAINER_USER}:${CONTAINER_GROUP} /build/node_modules/@ministryofjustice/frontend/moj/assets/images/. ${APP_ROOT}/static/assets/images

COPY --chown=${CONTAINER_USER}:${CONTAINER_GROUP} manage.py ${APP_ROOT}/manage.py
COPY --chown=${CONTAINER_USER}:${CONTAINER_GROUP} dashboard_service ${APP_ROOT}/dashboard_service
COPY --chown=${CONTAINER_USER}:${CONTAINER_GROUP} templates ${APP_ROOT}/templates
COPY --chown=${CONTAINER_USER}:${CONTAINER_GROUP} tests ${APP_ROOT}/tests
COPY --chown=${CONTAINER_USER}:${CONTAINER_GROUP} pyproject.toml ${APP_ROOT}/pyproject.toml

RUN mkdir -p /app/staticfiles && chown ${CONTAINER_USER}:${CONTAINER_GROUP} /app/staticfiles

USER ${CONTAINER_USER}
WORKDIR ${APP_ROOT}

# collect static using production settings, but ONLY for this command
RUN python manage.py collectstatic --noinput --settings=dashboard_service.settings.production

EXPOSE 8000
ENTRYPOINT ["/docker-entrypoint.sh"]
