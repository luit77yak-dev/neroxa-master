# Master catalog — private commercial interface

Status: CANDIDATE ONLY. No SQL, grants, deploy, role creation or Data API activation.

The approved administrative order role is insufficient for catalog writes and remains unchanged. This follow-on branch preserves the independently approved PR 99 head. The catalog page uses fixed same-origin endpoints instead of direct table CRUD. The full Master shell, platform access and onboarding consumers still require adaptation.

Server contract: POST /api/commercial/master/catalog/{access,instances,read,theme,save-category,delete-category,save-product,delete-product}. No generic table, filter or RPC proxy. Verify Cloudflare admission and online Supabase Auth (issuer, sub, session, AAL), then database membership and scope. Platform read/manage permissions must be distinguished; no organization-wide bypass for a store operator. Require fixed SQL, server-side field allowlists, server-derived organization_id, cross-instance category checks, and atomic audit receipt on each mutation. Preserve metadata by merging only allowed metadata_patch keys on the server; no browser-supplied arbitrary metadata replacement. No SQL executed in this review.

Observed existing policies include permissive legacy platform product policies with c.instance_id = c.instance_id; do not rely on that predicate for cross-instance isolation. Require explicit matching instance on all reads/writes and scoped joins for addon groups, addons and product links. Preserve SQL checkout and the two existing runtime roles.

Still required: fixed database functions / dedicated least-privilege role after independent review; grouped addon editor and server endpoints; availability and delivery configuration; platform shell and onboarding consumers; Worker composition and protected real end-to-end tests. No claim of live functionality.
