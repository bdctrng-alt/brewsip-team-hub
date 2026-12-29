import { MutationCache, QueryClient } from "@tanstack/react-query";
import { createRouter } from "@tanstack/react-router";
import { routeTree } from "./routeTree.gen";
import { notifySaved } from "./lib/saved-toast";

export const getRouter = () => {
  // One client per request: a module-level QueryClient leaks cached data between SSR requests.
  const queryClient: QueryClient = new QueryClient({
    mutationCache: new MutationCache({
      onSuccess: (data, _vars, _ctx, mutation) => {
        notifySaved(data, !!mutation.meta?.["quiet"]);
        // The number on the bell is on every page: whatever was just approved must leave it.
        void queryClient.invalidateQueries({ queryKey: ["v1-inbox"] });
      },
    }),
  });

  const router = createRouter({
    routeTree,
    context: { queryClient },
    scrollRestoration: true,
    // Lets Query own freshness; set caching defaults on the QueryClient, not the router.
    defaultPreloadStaleTime: 0,
  });

  return router;
};
