import { sanitizeNextPath } from "@/lib/auth/nextPath";
import { useState, useEffect } from "react";
import { useNavigate, useSearchParams } from "@/lib/router-compat";
import { useAuth } from "@/hooks/useAuth";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { toast } from "sonner";
import { Loader2, Eye, EyeOff, Layers, ArrowRight, Shield } from "@/ui/icons";
import { logErrorSafely } from "@/lib/errorHandler";
import { supabase } from "@/integrations/supabase/client";
import { Alert, AlertDescription, AlertTitle } from "@/components/ui/alert";
import {
  ACCOUNT_INACTIVE_MESSAGE,
  SESSION_ENDED_MESSAGE,
  consumeAuthReason,
  onAuthReason,
  peekAuthReason,
  type AuthReason,
} from "@/lib/accountInactive";

export default function Auth() {
  const navigate = useNavigate();
  const [searchParams] = useSearchParams();
  const { user, signIn, signUp, loading: authLoading } = useAuth();

  // Preserve any `?next=/...` so callers (e.g. the MCP OAuth consent page)
  // return the user to the URL they came from. Only accept same-origin
  // relative paths.
  const rawNext = searchParams.get("next");
  // Frozen at first render: after a successful sign-in navigates away, this
  // page re-renders on the new URL (without `next`) before unmounting, and a
  // recomputed value would send the user to /dashboard instead.
  const [safeNext] = useState(() => sanitizeNextPath(rawNext));

  // Why the person is back at the sign-in page. The notice is raised on the page he
  // was on, which the redirect destroys, and the sign-out event can arrive after this
  // page mounts, so the reason is both read here and subscribed to.
  const [authReason, setAuthReason] = useState<AuthReason | null>(() =>
    peekAuthReason(),
  );

  useEffect(() => {
    setAuthReason(consumeAuthReason());
    return onAuthReason(() => setAuthReason(consumeAuthReason()));
  }, []);

  const [isLoading, setIsLoading] = useState(false);
  const [showPassword, setShowPassword] = useState(false);

  // Login form
  const [loginEmail, setLoginEmail] = useState("");
  const [loginPassword, setLoginPassword] = useState("");

  // Signup form
  const [signupEmail, setSignupEmail] = useState("");
  const [signupPassword, setSignupPassword] = useState("");
  const [signupName, setSignupName] = useState("");

  useEffect(() => {
    if (user) {
      navigate(safeNext, { replace: true });
    }
  }, [user, navigate, safeNext]);

  const handleLogin = async (e: React.FormEvent) => {
    e.preventDefault();

    if (!loginEmail || !loginPassword) {
      toast.error("يرجى إدخال البريد الإلكتروني وكلمة المرور");
      return;
    }

    setIsLoading(true);
    const { error } = await signIn(loginEmail, loginPassword);
    setIsLoading(false);

    if (error) {
      logErrorSafely("Auth.handleLogin", error);
      // رسالة موحدة لجميع أخطاء المصادقة - لا تكشف تفاصيل الخطأ
      toast.error(
        "فشل تسجيل الدخول. يرجى التحقق من البيانات والمحاولة مرة أخرى",
      );
    } else {
      toast.success("تم تسجيل الدخول بنجاح");
      navigate(safeNext, { replace: true });
    }
  };

  const handleSignup = async (e: React.FormEvent) => {
    e.preventDefault();

    if (!signupEmail || !signupPassword || !signupName) {
      toast.error("يرجى إدخال جميع البيانات المطلوبة");
      return;
    }

    if (signupPassword.length < 6) {
      toast.error("كلمة المرور يجب أن تكون 6 أحرف على الأقل");
      return;
    }

    setIsLoading(true);
    const { error } = await signUp(signupEmail, signupPassword, signupName);
    setIsLoading(false);

    if (error) {
      logErrorSafely("Auth.handleSignup", error);
      if (error.message === "SIGNUP_RATE_LIMITED") {
        toast.error(
          "محاولات تسجيل كتير على نفس البريد أو نفس الشبكة. جرّب تاني بعد ساعة.",
        );
      } else if (error.message === "SIGNUP_GATE_UNAVAILABLE") {
        toast.error("تعذّر التحقق من طلب التسجيل دلوقتي. جرّب تاني.");
      } else {
        // رسالة موحدة لأخطاء التسجيل - لا تكشف تفاصيل الخطأ
        toast.error(
          "فشل إنشاء الحساب. يرجى التحقق من البيانات والمحاولة مرة أخرى",
        );
      }
    } else {
      toast.success("تم إنشاء الحساب بنجاح");
      navigate(safeNext, { replace: true });
    }
  };

  const handleGoogle = async () => {
    setIsLoading(true);
    // Route the Google callback back through /auth so the same `next` handoff
    // applies (a bare origin drops the user on `/` and loses the MCP consent URL).
    // Same-origin only: no hardcoded localhost, the redirect stays on whatever
    // domain the app is served from.
    const redirectTo = `${window.location.origin}/auth?next=${encodeURIComponent(safeNext)}`;
    // Direct Supabase OAuth: no broker hop, so nothing depends on a server route.
    const { error } = await supabase.auth.signInWithOAuth({
      provider: "google",
      options: { redirectTo },
    });
    if (error) {
      setIsLoading(false);
      logErrorSafely("Auth.handleGoogle", error);
      toast.error("تعذّر تسجيل الدخول عبر Google. حاول مرة أخرى.");
    }
    // On success the browser leaves the page for Google, so nothing to reset.
  };

  if (authLoading) {
    return (
      <div className="min-h-screen flex items-center justify-center bg-background">
        <Loader2 className="h-8 w-8 animate-spin text-primary" />
      </div>
    );
  }

  return (
    <div className="min-h-screen flex items-center justify-center bg-gradient-to-br from-background via-background to-primary/5 p-4">
      <div className="w-full max-w-md animate-fade-in">
        {/* Logo Section */}
        <div className="text-center mb-8">
          <div className="inline-flex items-center justify-center w-16 h-16 rounded-2xl bg-gradient-to-br from-primary to-violet-500 mb-4 shadow-lg shadow-primary/25">
            <Layers className="h-8 w-8 text-white" />
          </div>
          <h1 className="text-3xl font-bold bg-gradient-to-l from-primary to-violet-500 bg-clip-text text-transparent">
            نظرة
          </h1>
          <p className="text-muted-foreground mt-2">نظام إدارة الأعمال الذكي</p>
        </div>

        {authReason === "inactive" && (
          <Alert variant="destructive" className="mb-4" role="alert">
            <Shield className="h-4 w-4" />
            <AlertTitle>الحساب موقوف</AlertTitle>
            <AlertDescription>{ACCOUNT_INACTIVE_MESSAGE}</AlertDescription>
          </Alert>
        )}

        {authReason === "expired" && (
          <Alert className="mb-4" role="alert">
            <Shield className="h-4 w-4" />
            <AlertTitle>انتهت الجلسة</AlertTitle>
            <AlertDescription>{SESSION_ENDED_MESSAGE}</AlertDescription>
          </Alert>
        )}

        <Card className="border-0 shadow-xl glass">
          <CardHeader className="text-center pb-2">
            <CardTitle className="text-xl">الدخول إلى النظام</CardTitle>
            <CardDescription>سجل دخولك أو أنشئ حساباً جديداً</CardDescription>
          </CardHeader>
          <CardContent>
            <Tabs defaultValue="login" className="w-full">
              <TabsList className="grid w-full grid-cols-2 mb-6">
                <TabsTrigger value="login">تسجيل الدخول</TabsTrigger>
                <TabsTrigger value="signup">حساب جديد</TabsTrigger>
              </TabsList>

              {/* Login Tab */}
              <TabsContent value="login">
                <form onSubmit={handleLogin} className="space-y-4">
                  <div className="space-y-2">
                    <Label htmlFor="login-email">البريد الإلكتروني</Label>
                    <Input
                      id="login-email"
                      type="email"
                      placeholder="example@domain.com"
                      value={loginEmail}
                      onChange={(e) => setLoginEmail(e.target.value)}
                      className="text-end"
                      dir="ltr"
                    />
                  </div>

                  <div className="space-y-2">
                    <Label htmlFor="login-password">كلمة المرور</Label>
                    <div className="relative">
                      <Input
                        id="login-password"
                        type={showPassword ? "text" : "password"}
                        placeholder="••••••••"
                        value={loginPassword}
                        onChange={(e) => setLoginPassword(e.target.value)}
                        className="text-end ps-10"
                        dir="ltr"
                      />
                      <button
                        type="button"
                        onClick={() => setShowPassword(!showPassword)}
                        className="absolute end-3 top-1/2 -translate-y-1/2 text-muted-foreground hover:text-foreground"
                      >
                        {showPassword ? (
                          <EyeOff className="h-4 w-4" />
                        ) : (
                          <Eye className="h-4 w-4" />
                        )}
                      </button>
                    </div>
                  </div>

                  <Button type="submit" className="w-full" disabled={isLoading}>
                    {isLoading ? (
                      <>
                        <Loader2 className="ms-2 h-4 w-4 animate-spin" />
                        جاري تسجيل الدخول...
                      </>
                    ) : (
                      "تسجيل الدخول"
                    )}
                  </Button>
                  <button
                    type="button"
                    onClick={() => navigate("/forgot-password")}
                    className="block w-full text-sm text-primary hover:text-primary/80 transition-colors text-center"
                  >
                    نسيت كلمة المرور؟
                  </button>
                </form>
              </TabsContent>

              {/* Signup Tab */}
              <TabsContent value="signup">
                <form onSubmit={handleSignup} className="space-y-4">
                  <div className="space-y-2">
                    <Label htmlFor="signup-name">الاسم الكامل</Label>
                    <Input
                      id="signup-name"
                      type="text"
                      placeholder="أحمد محمد"
                      value={signupName}
                      onChange={(e) => setSignupName(e.target.value)}
                    />
                  </div>

                  <div className="space-y-2">
                    <Label htmlFor="signup-email">البريد الإلكتروني</Label>
                    <Input
                      id="signup-email"
                      type="email"
                      placeholder="example@domain.com"
                      value={signupEmail}
                      onChange={(e) => setSignupEmail(e.target.value)}
                      className="text-end"
                      dir="ltr"
                    />
                  </div>

                  <div className="space-y-2">
                    <Label htmlFor="signup-password">كلمة المرور</Label>
                    <div className="relative">
                      <Input
                        id="signup-password"
                        type={showPassword ? "text" : "password"}
                        placeholder="6 أحرف على الأقل"
                        value={signupPassword}
                        onChange={(e) => setSignupPassword(e.target.value)}
                        className="text-end ps-10"
                        dir="ltr"
                      />
                      <button
                        type="button"
                        onClick={() => setShowPassword(!showPassword)}
                        className="absolute end-3 top-1/2 -translate-y-1/2 text-muted-foreground hover:text-foreground"
                      >
                        {showPassword ? (
                          <EyeOff className="h-4 w-4" />
                        ) : (
                          <Eye className="h-4 w-4" />
                        )}
                      </button>
                    </div>
                  </div>

                  <Button type="submit" className="w-full" disabled={isLoading}>
                    {isLoading ? (
                      <>
                        <Loader2 className="ms-2 h-4 w-4 animate-spin" />
                        جاري إنشاء الحساب...
                      </>
                    ) : (
                      "إنشاء حساب جديد"
                    )}
                  </Button>
                </form>
              </TabsContent>
            </Tabs>

            <div className="relative my-6">
              <div className="absolute inset-0 flex items-center">
                <span className="w-full border-t border-border" />
              </div>
              <div className="relative flex justify-center text-xs uppercase">
                <span className="bg-card px-2 text-muted-foreground">أو</span>
              </div>
            </div>

            <Button
              type="button"
              variant="outline"
              className="w-full"
              onClick={handleGoogle}
              disabled={isLoading}
            >
              <svg
                className="ms-2 h-4 w-4"
                viewBox="0 0 24 24"
                aria-hidden="true"
              >
                <path
                  fill="#4285F4"
                  d="M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92c-.26 1.37-1.04 2.53-2.21 3.31v2.77h3.57c2.08-1.92 3.28-4.74 3.28-8.09z"
                />
                <path
                  fill="#34A853"
                  d="M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.77c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84C3.99 20.53 7.7 23 12 23z"
                />
                <path
                  fill="#FBBC05"
                  d="M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.07H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.93l2.85-2.22.81-.62z"
                />
                <path
                  fill="#EA4335"
                  d="M12 5.38c1.62 0 3.06.56 4.21 1.64l3.15-3.15C17.45 2.09 14.97 1 12 1 7.7 1 3.99 3.47 2.18 7.07l3.66 2.84c.87-2.6 3.3-4.53 6.16-4.53z"
                />
              </svg>
              تسجيل الدخول عبر Google
            </Button>
          </CardContent>
        </Card>

        <div className="text-center mt-6 space-y-3">
          <p className="text-sm text-muted-foreground">
            نظام ERP متكامل لإدارة الأعمال
          </p>
          <div className="flex items-center justify-center gap-3">
            <Button
              variant="ghost"
              size="sm"
              onClick={() => navigate("/landing")}
              className="text-primary hover:text-primary/80"
            >
              <ArrowRight className="ms-2 h-4 w-4" />
              العودة للصفحة الرئيسية
            </Button>
            <Button
              variant="ghost"
              size="sm"
              onClick={() => navigate("/platform/auth")}
              className="text-muted-foreground hover:text-foreground"
            >
              <Shield className="ms-2 h-4 w-4" />
              دخول المنصة
            </Button>
          </div>
        </div>
      </div>
    </div>
  );
}
