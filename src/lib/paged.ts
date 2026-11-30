/** The most rows the server returns for one request. */
export const PAGE_SIZE = 1000

type Page<T> = PromiseLike<{ data: T[] | null; error: unknown }>

/** Reads every row of a query, a page at a time; `build` must order the query by a unique key so the pages do not overlap. */
export async function fetchAll<T>(build: (from: number, to: number) => Page<T>, from = 0): Promise<T[]> {
  const { data, error } = await build(from, from + PAGE_SIZE - 1)
  if (error) throw error instanceof Error ? error : new Error((error as { message?: string }).message ?? String(error))
  const rows = data ?? []
  return rows.length < PAGE_SIZE ? rows : [...rows, ...(await fetchAll(build, from + PAGE_SIZE))]
}
