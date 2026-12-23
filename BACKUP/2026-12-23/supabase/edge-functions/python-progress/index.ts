Deno.serve(() => new Response(
  JSON.stringify({ error: "This progress-share endpoint has been retired." }),
  {
    status: 410,
    headers: {
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
      "Access-Control-Allow-Origin": "*",
    },
  },
));