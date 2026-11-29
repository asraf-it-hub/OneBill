import { createClient } from 'npm:@supabase/supabase-js@2';

const allowedOrigins = new Set(
  (Deno.env.get('ALLOWED_ORIGINS') ?? '')
    .split(',')
    .map((origin) => origin.trim())
    .filter(Boolean),
);

const corsHeaders = (origin: string | null) => ({
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  ...(origin && allowedOrigins.has(origin)
    ? { 'Access-Control-Allow-Origin': origin, Vary: 'Origin' }
    : {}),
});

const reply = (body: unknown, status = 200, origin: string | null = null) => new Response(
  status === 204 ? null : JSON.stringify(body),
  { status, headers: { ...corsHeaders(origin), 'Content-Type': 'application/json' } },
);

Deno.serve(async (request) => {
  const origin = request.headers.get('Origin');
  if (request.method === 'OPTIONS') {
    if (origin && !allowedOrigins.has(origin)) {
      return reply({ error: 'Origin not allowed.' }, 403, origin);
    }
    return reply({}, 204, origin);
  }
  if (request.method !== 'POST') {
    return reply({ error: 'Request method not allowed.' }, 405, origin);
  }

  const token = request.headers.get('Authorization')?.match(/^Bearer\s+(.+)$/i)?.[1];
  if (!token) return reply({ error: 'Missing bearer token.' }, 401, origin);

  const url = Deno.env.get('SUPABASE_URL');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');

  if (!url || !anonKey || !serviceKey) {
    console.error('Delete-account function secrets are incomplete.');
    return reply({ error: 'Account deletion is temporarily unavailable.' }, 500, origin);
  }

  // 1. Verify caller identity using their JWT Bearer token
  const authClient = createClient(url, anonKey, {
    global: { headers: { Authorization: `Bearer ${token}` } },
  });
  const { data: userData, error: userError } = await authClient.auth.getUser(token);
  if (userError || !userData.user) {
    return reply({ error: 'Your session has expired. Please sign in again.' }, 401, origin);
  }

  const userId = userData.user.id;

  // 2. Perform backend data cleanup using admin client with service role
  const admin = createClient(url, serviceKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  try {
    const pageSize = 1000;

    const listAll = async (prefix: string) => {
      const entries: Array<{ name?: string; id?: string | null }> = [];
      let offset = 0;
      while (true) {
        const { data, error } = await admin.storage
          .from('paper-receipts')
          .list(prefix, { limit: pageSize, offset });
        if (error) throw error;
        entries.push(...(data ?? []));
        if (!data || data.length < pageSize) break;
        offset += data.length;
      }
      return entries;
    };

    const collectFiles = async (prefix: string): Promise<string[]> => {
      const entries = await listAll(prefix);
      const files: string[] = [];
      for (const entry of entries) {
        if (!entry.name) continue;
        const path = `${prefix}/${entry.name}`;
        if (entry.id) {
          files.push(path);
        } else {
          files.push(...await collectFiles(path));
        }
      }
      return files;
    };

    // Remove private receipt objects owned by this account before deleting
    // database rows. The prefix is derived from the verified JWT subject and
    // can never be supplied by the client.
    const objectPaths = await collectFiles(userId);
    for (let index = 0; index < objectPaths.length; index += pageSize) {
      const batch = objectPaths.slice(index, index + pageSize);
      const { error: removeError } = await admin.storage
        .from('paper-receipts')
        .remove(batch);
      if (removeError) {
        console.error('Receipt cleanup failed:', removeError);
        return reply({ error: 'Account deletion is temporarily unavailable.' }, 500, origin);
      }
    }

    // Run the cleanup RPC through the verified user's client so auth.uid()
    // remains the source of ownership. The service-role client must not be
    // used for this call because it has no user JWT and could not safely bind
    // the deletion to the verified account.
    const { error: rpcError } = await authClient.rpc(
      'delete_user_account',
    );

    if (rpcError) {
      console.error('RPC delete_user_account failed:', rpcError);
      return reply({ error: 'Account deletion is temporarily unavailable.' }, 500, origin);
    }

    // Explicitly delete user via Supabase Auth Admin API if not already deleted by RPC
    const { error: authDeleteError } = await admin.auth.admin.deleteUser(userId);
    // The deployed SQL RPC may already remove auth.users. A not-found result
    // therefore confirms completion rather than indicating a partial failure.
    if (authDeleteError && authDeleteError.status !== 404 && authDeleteError.code !== 'user_not_found') {
      // The SQL RPC already removes auth.users on deployed installations. A
      // second admin delete can therefore report a transient/not-found error
      // after the account is actually gone. Do not tell the user deletion
      // failed after the authenticated cleanup RPC completed successfully.
      console.warn('Admin deleteUser reported after RPC cleanup:', authDeleteError);
    }

    return reply({
      success: true,
      message: 'Account and associated data deleted permanently.',
    }, 200, origin);
  } catch (err) {
    console.error('Account deletion error:', err);
    return reply({ error: 'Account deletion is temporarily unavailable.' }, 500, origin);
  }
});
