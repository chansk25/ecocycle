import {createClient} from "npm:@supabase/supabase-js@2";
import {publishableKey,secretKey} from "../_shared/api_keys.ts";
import {activeBinLocationAdmin,geoapifyLocationSearch,handleBinLocationSearch,searchCors} from "../_shared/bin_location_search.ts";

Deno.serve(async(request) => {
  if (request.method === "OPTIONS") return new Response(null,{headers:searchCors});
  const url = Deno.env.get("SUPABASE_URL"), publicKey = publishableKey(), serverKey = secretKey();
  if (!url || !publicKey || !serverKey) {
    return Response.json({error:"Location search is unavailable."},{status:503,headers:searchCors});
  }
  const auth = createClient(url,publicKey,{auth:{persistSession:false,autoRefreshToken:false}});
  const db = createClient(url,serverKey,{auth:{persistSession:false,autoRefreshToken:false}});
  return handleBinLocationSearch(request,{
    async authorize(token) {
      const {data,error} = await auth.auth.getUser(token);
      if (error || !data.user) return "invalid";
      const {data:profile,error:profileError} = await db.from("profiles")
        .select("role,status,deleted_at").eq("id",data.user.id).maybeSingle();
      if (profileError) throw new Error("Account check unavailable.");
      return activeBinLocationAdmin(profile) ? "admin" : "other";
    },
    async claimSlot() {
      const {data,error} = await db.rpc("claim_reverse_geocode_slot");
      if (error) throw new Error("Location search unavailable.");
      return data === true;
    },
    search(query) { return geoapifyLocationSearch(query,Deno.env.get("GEOAPIFY_API_KEY") ?? ""); },
  });
});
