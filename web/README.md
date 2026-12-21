# Ahly web demo

Both Ahly apps (the elder app and Ahly Family) running in one browser page, plus the project's story page. Vite, React and TypeScript, deployed on Vercel. See the main README at the repo root.

```sh
npm install
npm run dev     # http://localhost:5173
npm run build   # type-check and build into dist/
```

The page talks to the deployed Supabase functions with the public anon key in `src/lib/supabase.ts`. That key is safe to ship: row-level security and per-user quotas protect the data and the bills.
