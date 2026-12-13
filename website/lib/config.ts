export const config = {
  appName: process.env.NEXT_PUBLIC_APP_NAME || "Fitnest",
  apiUrl: (process.env.NEXT_PUBLIC_API_URL || "http://localhost:8000").replace(/\/$/, ""),
  androidAppUrl: process.env.NEXT_PUBLIC_ANDROID_APP_URL || "",
  iosAppUrl: process.env.NEXT_PUBLIC_IOS_APP_URL || "",
  supportEmail: process.env.NEXT_PUBLIC_SUPPORT_EMAIL || "",
};

export const apiBase = `${config.apiUrl}/api/v1`;
