// The native Workers module is supplied by the runtime, not npm.
// Only its environment is used; the dedicated binding is narrowed at runtime.
declare module "cloudflare:workers" {
  export const env: unknown;
}
