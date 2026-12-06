package com.mae134.equipmentinspection;

import java.sql.Connection;
import java.sql.SQLException;
import javax.sql.DataSource;
import org.springframework.beans.factory.InitializingBean;
import org.springframework.boot.hibernate.autoconfigure.HibernatePropertiesCustomizer;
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
  HibernatePropertiesCustomizer bootstrapSchemaMode(Bootstrap bootstrap) {
    return properties -> {
      if (bootstrap.existingPostgres && "update".equals(properties.get("hibernate.hbm2ddl.auto"))) {
        properties.put("hibernate.hbm2ddl.auto", "validate");
      }
    };
  }

  @Bean
  @DependsOn("entityManagerFactory")
  InitializingBean seedNewDatabase(Bootstrap bootstrap) {
    return bootstrap::finish;
  }

  static final class Bootstrap implements AutoCloseable {

    private Connection connection;
    private boolean existingPostgres;
    private final boolean development;
    private final boolean demoData;

    Bootstrap(DataSource dataSource, boolean development, boolean demoData, boolean requireEmpty)
        throws SQLException {
      this.development = development;
      this.demoData = demoData;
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
        if (requireEmpty && existingPostgres) {
          throw new IllegalStateException("Local initialization requires an empty database.");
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
