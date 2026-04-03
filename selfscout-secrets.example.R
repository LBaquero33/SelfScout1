# Copy this file to selfscout-secrets.R and fill values before deploy.
# Using discrete host/user/password fields avoids URL-encoding issues.

Sys.setenv(
  SELFSCOUT_DB_BACKEND = "postgres",
  SELFSCOUT_DB_URL = "",
  SELFSCOUT_DB_HOST = "db.YOUR_PROJECT_REF.supabase.co",
  SELFSCOUT_DB_PORT = "5432",
  SELFSCOUT_DB_NAME = "postgres",
  SELFSCOUT_DB_USER = "postgres",
  SELFSCOUT_DB_PASSWORD = "YOUR_PASSWORD",
  SELFSCOUT_DB_SSLMODE = "require",
  SELFSCOUT_DB_GSSENCMODE = "disable",
  SELFSCOUT_PDF_LIGHT_MODE = "0",
  SELFSCOUT_PASSWORD_SALT = "REPLACE_WITH_LONG_RANDOM_SECRET",
  SELFSCOUT_RECOVERY_SALT = "REPLACE_WITH_ANOTHER_LONG_RANDOM_SECRET"
)
