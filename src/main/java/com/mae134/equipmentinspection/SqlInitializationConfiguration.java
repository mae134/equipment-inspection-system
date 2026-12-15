package com.mae134.equipmentinspection;

import java.sql.Connection;
import java.sql.SQLException;
import javax.sql.DataSource;
import org.springframework.beans.factory.InitializingBean;
import org.springframework.boot.jpa.autoconfigure.EntityManagerFactoryDependsOnPostProcessor;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.DependsOn;
import org.springframework.context.annotation.Profile;
import org.springframework.core.env.Environment;
import org.springframework.core.io.ClassPathResource;
import org.springframework.jdbc.datasource.init.ResourceDatabasePopulator;

@Configuration(proxyBeanMethods = false)
@Profile("!user-registration & !user-deletion")
class SqlInitializationConfiguration {

  @Bean
  Bootstrap databaseBootstrap(DataSource dataSource, Environment environment) throws SQLException {
    boolean development = environment.matchesProfiles("dev");
    boolean demoData =
        parseDemoData(environment.getProperty("app.seed.demo-data", Boolean.toString(development)));
    boolean requireEmpty = environment.getProperty("app.init.require-empty", Boolean.class, false);
    return new Bootstrap(dataSource, development, demoData, requireEmpty);
  }

  static boolean parseDemoData(String value) {
    return switch (value) {
      case "true" -> true;
      case "false" -> false;
      default -> throw new IllegalArgumentException("APP_SEED_DEMO_DATA must be true or false.");
    };
  }

  @Bean
  static EntityManagerFactoryDependsOnPostProcessor bootstrapBeforeHibernate() {
    return new EntityManagerFactoryDependsOnPostProcessor("databaseBootstrap");
  }

  @Bean
  @DependsOn("entityManagerFactory")
  InitializingBean seedNewDatabase(Bootstrap bootstrap) {
    return bootstrap::finish;
  }

  static final class Bootstrap implements AutoCloseable {

    private static final String INITIALIZATION_MARKER = "equipment_inspection_init_pending";

    private Connection connection;
    private boolean existingPostgres;
    private final boolean development;
    private final boolean demoData;
    private final boolean requireEmpty;

    Bootstrap(DataSource dataSource, boolean development, boolean demoData, boolean requireEmpty)
        throws SQLException {
      this.development = development;
      this.demoData = demoData;
      this.requireEmpty = requireEmpty;
      connection = dataSource.getConnection();
      try {
        if (!"PostgreSQL".equals(connection.getMetaData().getDatabaseProductName())) {
          close();
          if (requireEmpty) {
            throw new IllegalStateException("Local initialization requires PostgreSQL.");
          }
          return;
        }

        // DB 単位のロックをスキーマ確認からシードのコミットまで保持する。
        connection.setAutoCommit(false);
        if (!query("SELECT pg_try_advisory_xact_lock(146169003)")) {
          throw new IllegalStateException(
              "Another application startup is initializing this database.");
        }
        if (query("SELECT to_regnamespace('" + INITIALIZATION_MARKER + "') IS NOT NULL")) {
          throw new IllegalStateException(
              "Local database initialization was interrupted. Preserve this database and see "
                  + "docs/development/docker-compose.md for recovery.");
        }
        existingPostgres =
            query(
                """
                SELECT EXISTS (
                  SELECT FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
                  WHERE left(n.nspname, 3) <> 'pg_' AND n.nspname <> 'information_schema'
                  UNION ALL
                  SELECT FROM pg_namespace
                  WHERE left(nspname, 3) <> 'pg_'
                    AND nspname NOT IN ('public', 'information_schema')
                )
                """);
        if (requireEmpty) {
          // 明示的な初期化では、ローカルランチャーと同じ条件で既存オブジェクトを拒否する。
          if (existingPostgres
              || query(
                  """
                  SELECT EXISTS (
                    SELECT FROM pg_proc p JOIN pg_namespace n ON p.pronamespace = n.oid
                    WHERE left(n.nspname, 3) <> 'pg_' AND n.nspname <> 'information_schema'
                    UNION ALL SELECT FROM pg_extension WHERE extname <> 'plpgsql'
                    UNION ALL SELECT FROM pg_event_trigger
                    UNION ALL
                    SELECT FROM pg_type t JOIN pg_namespace n ON t.typnamespace = n.oid
                    WHERE left(n.nspname, 3) <> 'pg_' AND n.nspname <> 'information_schema'
                  )
                  """)) {
            throw new IllegalStateException("Local initialization requires an empty database.");
          }
          // Publish the marker before Hibernate starts, without releasing the transaction lock.
          try (var markerConnection = dataSource.getConnection();
              var statement = markerConnection.createStatement()) {
            markerConnection.setAutoCommit(false);
            statement.executeUpdate("CREATE SCHEMA " + INITIALIZATION_MARKER);
            markerConnection.commit();
          }
        }
      } catch (SQLException | RuntimeException failure) {
        try {
          close();
        } catch (SQLException cleanupFailure) {
          failure.addSuppressed(cleanupFailure);
        }
        throw failure;
      }
    }

    private boolean query(String sql) throws SQLException {
      try (var statement = connection.createStatement()) {
        statement.setQueryTimeout(5);
        try (var result = statement.executeQuery(sql)) {
          if (!result.next()) {
            throw new SQLException("Database bootstrap check returned no result.");
          }
          return result.getBoolean(1);
        }
      }
    }

    void finish() throws SQLException {
      if (connection == null) {
        return;
      }
      try {
        if (!existingPostgres && (demoData || development)) {
          var scripts = new ResourceDatabasePopulator();
          if (demoData) {
            scripts.addScript(new ClassPathResource("data.sql"));
          }
          if (development) {
            scripts.addScript(new ClassPathResource("data-dev.sql"));
          }
          scripts.populate(connection);
        }
        if (requireEmpty) {
          try (var statement = connection.createStatement()) {
            statement.executeUpdate("DROP SCHEMA " + INITIALIZATION_MARKER);
          }
        }
        connection.commit();
      } finally {
        close();
      }
    }

    @Override
    public void close() throws SQLException {
      if (connection != null) {
        try (var handle = connection) {
          connection = null;
          if (!handle.getAutoCommit()) {
            handle.rollback();
          }
        }
      }
    }
  }
}
