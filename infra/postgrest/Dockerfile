# Servico "api" do Easypanel (projeto app_financeiro): PostgREST atras de nginx em /rest/v1,
# para o no Supabase do n8n funcionar sem mudancas. So rede interna: nunca criar dominio aqui.
# Variaveis: PGRST_DB_URI, PGRST_DB_SCHEMAS, PGRST_JWT_SECRET, PGRST_SERVER_HOST=127.0.0.1,
# PGRST_SERVER_PORT=3001 (valores no .env, chaves PG_APP_*).
FROM postgrest/postgrest:v16.8 AS pgrst
FROM nginx:alpine
COPY --from=pgrst /bin/postgrest /usr/local/bin/postgrest
COPY nginx.conf /etc/nginx/conf.d/default.conf
EXPOSE 3000
ENTRYPOINT []
CMD ["sh", "-c", "nginx && exec postgrest"]
