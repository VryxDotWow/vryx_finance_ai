"""VRYX FINANCE AI - Streamlit entry point.

Initial scaffold only. No accounting or database operations are implemented
until the database design is approved.
"""

import streamlit as st

st.set_page_config(
    page_title="VRYX FINANCE AI",
    page_icon="📊",
    layout="wide",
)

st.title("VRYX FINANCE AI")
st.caption("GitHub-first project scaffold — database design pending approval.")

st.info(
    "The PostgreSQL ERD and data dictionary must be finalized before "
    "connecting this application to a database."
)
