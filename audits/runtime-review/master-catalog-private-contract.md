# Master catalog — private commercial interface

Status: CANDIDATE ONLY. No SQL, grants, deploy, role creation or Data API activation.

The approved administrative order role is insufficient for catalog writes and remains unchanged. This follow-on branch preserves the independently approved PR 99 head. The catalog page uses fixed same-origin endpoints instead of direct table CRUD. The full Master shell, platform access and onboarding consumers still require adaptation.

Server contract: POST /api/commercial/master/catalog/{access,instances,read,theme,save-category,delete-category,save-product,delete-product}. No generic table, filter or RPC proxy. Verify Cloudflare admission and online Supabase Auth (issuer, sub, session, AAL), then database membership and scope. Platform read/manage permissions must be distinguished; no organization-wide bypass for a store operator. Require fixed SQL, server-side field allowlists, server-derived organization_id, cross-instance category checks, and atomic audit receipt on each mutation. Preserve metadata by merging only allowed metadata_patch keys on the server; no browser-supplied arbitrary metadata replacement. No SQL executed in this review.

Observed existing policies include permissive legacy platform product policies with c.instance_id = c.instance_id; do not rely on that predicate for cross-instance isolation. Require explicit matching instance on all reads/writes and scoped joins for addon groups, addons and product links. Preserve SQL checkout and the two existing runtime roles.

Still required: fixed database functions / dedicated least-privilege role after independent review; grouped addon editor and server endpoints; availability and delivery configuration; platform shell and onboarding consumers; Worker composition and protected real end-to-end tests. No claim of live functionality.

## SQL candidate

The file `master-catalog-boundary.sql` implements the eight fixed operations already used by the catalog client and includes scoped read-only group data. Its default is closed: no dedicated runtime role exists, no grant is made, and public, Auth, buyer and order-admin execution is explicitly revoked. It requires active AAL2 platform identity, a live matching session and explicit instance membership. Mutations require both platform admin and instance management authority. Audit is written within the same transaction. The Worker must only acknowledge commit after the database transaction actually commits. No production execution occurred.

This is a review candidate, not proof of live behavior. Group mutations and UI, full Master onboarding and shell, secure server transport, dedicated runtime credential and isolated negative tests remain open. The platform scope is deliberately narrower than historical global platform privileges: founders need explicit instance membership before managing a catalog. Review that choice before admission.

## Group configuration

The ninth fixed operation, `save-group`, takes a complete group snapshot with name, limits, activation, ordered addons and product IDs. Existing addon identities are preserved; omitted addons become inactive rather than being deleted. Inactive groups must be unlinked. The operation validates both ends of every link, rejects duplicates and impossible required selections, and commits one atomic audit receipt. The browser may not supply organization identity or arbitrary SQL. This is an unadmitted candidate; full runtime and actual production Auth remain untested.
