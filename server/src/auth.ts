import { createRemoteJWKSet, jwtVerify } from "jose";

const issuer = process.env.SUPABASE_JWT_ISSUER;
const jwksUrl = process.env.SUPABASE_JWKS_URL;
if (!issuer || !jwksUrl) {
  throw new Error("Set SUPABASE_JWT_ISSUER and SUPABASE_JWKS_URL.");
}
const jwks = createRemoteJWKSet(new URL(jwksUrl));

export async function authenticate(header: string | undefined): Promise<string> {
  if (!header?.startsWith("Bearer ")) throw new Error("Missing bearer token.");
  const token = header.slice(7).trim();
  if (!token) throw new Error("Missing bearer token.");
  const { payload } = await jwtVerify(token, jwks, { issuer });
  if (typeof payload.sub !== "string" || payload.sub.length === 0) {
    throw new Error("Token subject is missing.");
  }
  return payload.sub;
}
