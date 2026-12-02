# Tell Presto where in Superset each query comes from, so that its resource group
# selectors, metrics and logs can tell SQL Lab from dashboards while every Presto
# catalog keeps a single database connection in Superset. Superset passes SQL Lab
# as the source explicitly, and works out dashboards and Explore from the request's
# referrer. Work done with no request, such as reports and thumbnails, has no source.
# The Presto resource group selectors put superset-sqllab in its own group.
# See https://phabricator.wikimedia.org/T442963
import logging

presto_query_sources = {
    "SQL_LAB": "superset-sqllab",
    "DASHBOARD": "superset-dashboards",
    "CHART": "superset-explore",
}


def presto_query_source_mutator(uri, params, username, security_manager, source):
    try:
        if uri.get_backend_name() == "presto":
            params = dict(params or {})
            connect_args = dict(params.get("connect_args") or {})
            connect_args["source"] = presto_query_sources.get(getattr(source, "name", None), "superset")
            params["connect_args"] = connect_args
    except Exception:  # A label must never stop a query from running
        logging.getLogger(__name__).exception("Could not set the Presto query source")
    return uri, params


DB_CONNECTION_MUTATOR = presto_query_source_mutator
