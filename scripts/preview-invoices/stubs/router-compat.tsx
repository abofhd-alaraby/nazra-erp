/**
 * Preview router: static values instead of a live router instance.
 */
import { forwardRef, type ReactNode } from "react";

export function useNavigate() {
  return (_to: string, _opts?: unknown) => {};
}

export function useLocation() {
  return {
    pathname: "/invoices",
    search: "",
    hash: "",
    state: null,
    key: "preview",
  };
}

export function useParams<
  T extends Record<string, string | undefined> = Record<
    string,
    string | undefined
  >,
>(): T {
  return {} as T;
}

export function useSearchParams(): [URLSearchParams, (init: unknown) => void] {
  return [new URLSearchParams(""), () => {}];
}

export function useMatch(_pattern: unknown): null {
  return null;
}

export function matchPath(_pattern: unknown, _pathname: string): null {
  return null;
}

export const Link = forwardRef<
  HTMLAnchorElement,
  { to?: string; children?: ReactNode } & Record<string, unknown>
>(function Link({ to, children, ...rest }, ref) {
  return (
    <a ref={ref} href={typeof to === "string" ? to : "#"} {...rest}>
      {children}
    </a>
  );
});

export const NavLink = Link;

export function Navigate(_props: unknown) {
  return null;
}

export function Outlet() {
  return null;
}
