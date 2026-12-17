package com.mae134.equipmentinspection.user;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.mae134.equipmentinspection.exception.ResourceNotFoundException;
import com.mae134.equipmentinspection.inspection.InspectionRequest;
import com.mae134.equipmentinspection.inspection.InspectionService;
import com.mae134.equipmentinspection.inspectionrecord.InspectionRecordForm;
import com.mae134.equipmentinspection.inspectionrecord.InspectionRecordItemForm;
import com.mae134.equipmentinspection.inspectionrecord.InspectionRecordService;
import com.mae134.equipmentinspection.user.UserDeletionService.DeletionMode;
import jakarta.persistence.EntityManager;
import java.sql.DatabaseMetaData;
import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import javax.sql.DataSource;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.dao.PessimisticLockingFailureException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

@SpringBootTest(
    properties = {
      "spring.sql.init.mode=never",
      "spring.jpa.show-sql=false",
      "logging.level.org.hibernate.orm.jdbc.error=OFF"
    })
class UserDeletionServiceTest {
  @Autowired private UserDeletionService service;
  @Autowired private InspectionService inspectionService;
  @Autowired private InspectionRecordService recordService;
  @Autowired private EntityManager entityManager;
  @Autowired private UserRepository users;
  @Autowired private JdbcTemplate jdbc;
  @Autowired private DataSource dataSource;
  @Autowired private PlatformTransactionManager transactions;

  @DynamicPropertySource
  static void disposableDatabase(DynamicPropertyRegistry registry) {
    String port = System.getProperty("userDeletionTest.postgresPort", "");
    if (port.isEmpty()) {
      registry.add("spring.datasource.url", () -> "jdbc:h2:mem:deletion-service;LOCK_TIMEOUT=750");
      return;
    }

    // PostgreSQL 検証の接続先を専用のローカルテスト DB に限定する。
    if (!port.matches("[1-9][0-9]{0,4}")) {
      throw new IllegalArgumentException("Invalid disposable PostgreSQL test port.");
    }
    registry.add(
        "spring.datasource.url",
        () ->
            "jdbc:postgresql://127.0.0.1:"
                + port
                + "/user_deletion_phase2_test"
                + "?options=-c%20lock_timeout%3D750ms");
    registry.add("spring.datasource.driver-class-name", () -> "org.postgresql.Driver");
    registry.add("spring.datasource.username", () -> "user_deletion_phase2_test");
  }

  @ParameterizedTest
  @ValueSource(strings = {"ADMIN", "INSPECTOR"})
  void physicallyDeletesWithoutHistoryAndPreservesUnrelatedUsers(String role) {
    User target = createUser(role, true);
    User other = createUser(role, true);

    var preview = service.inspect("  " + target.getEmail() + "\t");
    assertThat(preview.mode()).isEqualTo(DeletionMode.PHYSICAL);
    assertThat(preview.active()).isTrue();
    assertThat(users.existsById(target.getId())).isTrue();
    assertThat(service.delete(preview)).isEqualTo(DeletionMode.PHYSICAL);
    assertThat(users.existsById(target.getId())).isFalse();
    assertThat(users.findById(other.getId()).orElseThrow().getEmail()).isEqualTo(other.getEmail());
  }

  @ParameterizedTest
  @ValueSource(strings = {"ADMIN", "INSPECTOR"})
  void logicallyDeletesAndPreservesIdentityAndInspectionHistory(String role) {
    User target = createUser(role, true);
    long inspection = createInspection(target);
    long item = createItem();
    jdbc.update(
        """
        insert into inspection_result (inspection_id, inspection_item_id, result, created_at, updated_at)
        values (?, ?, 'OK', current_timestamp, current_timestamp)
        """,
        inspection,
        item);

    var preview = service.inspect(target.getEmail());
    assertThat(preview.mode()).isEqualTo(DeletionMode.LOGICAL);
    assertThat(preview.relatedInspections()).isTrue();
    assertThat(users.findById(target.getId()).orElseThrow().getActive()).isTrue();
    assertThat(service.delete(preview)).isEqualTo(DeletionMode.LOGICAL);

    User stored = users.findById(target.getId()).orElseThrow();
    assertThat(stored.getActive()).isFalse();
    assertThat(stored.getName()).isEqualTo(target.getName());
    assertThat(stored.getRole()).isEqualTo(role);
    assertThat(stored.getEmail()).isEqualTo(target.getEmail());
    assertThat(stored.getPasswordHash()).isEqualTo(target.getPasswordHash());
    assertThat(stored.getUpdatedAt()).isAfter(preview.updatedAt());
    assertThat(
            jdbc.queryForObject(
                "select user_id from inspection where id = ?", Long.class, inspection))
        .isEqualTo(target.getId());
    assertThat(
            jdbc.queryForObject(
                "select result from inspection_result where inspection_id = ?",
                String.class,
                inspection))
        .isEqualTo("OK");

    var inactive = service.inspect(target.getEmail());
    assertThat(service.delete(inactive)).isEqualTo(DeletionMode.ALREADY_PROCESSED);
    assertThat(service.inspect(target.getEmail())).isEqualTo(inactive);
  }

  @Test
  void inactiveUserWithoutHistoryCanBePhysicallyDeleted() {
    User inactive = createUser("INSPECTOR", false);
    assertThat(service.delete(service.inspect(inactive.getEmail())))
        .isEqualTo(DeletionMode.PHYSICAL);
    assertThat(users.existsById(inactive.getId())).isFalse();
  }

  @Test
  void rejectsInvalidMissingAndUnsupportedTargets() {
    assertThatThrownBy(() -> service.inspect(" "))
        .isInstanceOf(UserDeletionService.InvalidInput.class);
    assertThatThrownBy(() -> service.inspect("broken"))
        .isInstanceOf(UserDeletionService.InvalidInput.class);
    assertThatThrownBy(() -> service.inspect("a".repeat(250) + "@example.test"))
        .isInstanceOf(UserDeletionService.InvalidInput.class);
    User target = createUser("ADMIN", true);
    assertThatThrownBy(() -> service.inspect(target.getEmail().toLowerCase(java.util.Locale.ROOT)))
        .isInstanceOf(UserDeletionService.TargetMissing.class);
    User unsupported = createUser("OTHER", true);
    assertThatThrownBy(() -> service.inspect(unsupported.getEmail()))
        .isInstanceOf(UserDeletionService.InvalidInput.class);

    var preview = service.inspect(target.getEmail());
    users.deleteById(target.getId());
    assertThatThrownBy(() -> service.delete(preview))
        .isInstanceOf(UserDeletionService.TargetMissing.class);
  }

  @Test
  void rejectsChangedTargetAndDoesNotSwitchMode() {
    User target = createUser("ADMIN", true);
    var original = service.inspect(target.getEmail());
    target.setName("Changed");
    users.saveAndFlush(target);
    assertThatThrownBy(() -> service.delete(original))
        .isInstanceOf(UserDeletionService.TargetChanged.class);
    var physical = service.inspect(target.getEmail());
    long inspection = createInspection(target);
    assertThatThrownBy(() -> service.delete(physical))
        .isInstanceOf(UserDeletionService.TargetChanged.class);
    var logical = service.inspect(target.getEmail());
    assertThat(jdbc.update("delete from inspection where id = ?", inspection)).isEqualTo(1);
    assertThatThrownBy(() -> service.delete(logical))
        .isInstanceOf(UserDeletionService.TargetChanged.class);
    assertThat(users.findById(target.getId()).orElseThrow().getActive()).isTrue();
  }

  @Test
  void verifiesUserForeignKeyAndRollsBackPhysicalDeletionOnIntegrityFailure() throws Exception {
    try (var connection = dataSource.getConnection()) {
      var metadata = connection.getMetaData();
      String usersTable = metadata.storesUpperCaseIdentifiers() ? "USERS" : "users";
      try (var keys = metadata.getExportedKeys(null, connection.getSchema(), usersTable)) {
        List<String> references = new ArrayList<>();
        while (keys.next()) {
          assertThat(keys.getShort("DELETE_RULE"))
              .isIn(
                  (short) DatabaseMetaData.importedKeyNoAction,
                  (short) DatabaseMetaData.importedKeyRestrict);
          assertThat(keys.getString("PKCOLUMN_NAME")).isEqualToIgnoringCase("id");
          references.add(keys.getString("FKTABLE_NAME") + "." + keys.getString("FKCOLUMN_NAME"));
        }
        assertThat(references)
            .containsExactly(
                metadata.storesUpperCaseIdentifiers()
                    ? "INSPECTION.USER_ID"
                    : "inspection.user_id");
      }
    }

    User target = createUser("ADMIN", true);
    var preview = service.inspect(target.getEmail());
    jdbc.execute("create table deletion_test_guard (user_id bigint references users(id))");
    try {
      jdbc.update("insert into deletion_test_guard values (?)", target.getId());
      assertThatThrownBy(() -> service.delete(preview))
          .isInstanceOf(DataIntegrityViolationException.class);
      assertThat(service.inspect(target.getEmail())).isEqualTo(preview);
      assertThat(jdbc.queryForObject("select user_id from deletion_test_guard", Long.class))
          .isEqualTo(target.getId());
    } finally {
      jdbc.execute("drop table deletion_test_guard");
    }
  }

  @Test
  void lockFailureLeavesTheTargetUnchanged() throws Exception {
    User target = createUser("ADMIN", true);
    var preview = service.inspect(target.getEmail());
    var locked = new CountDownLatch(1);
    var release = new CountDownLatch(1);
    try (var executor = Executors.newSingleThreadExecutor()) {
      var holder =
          executor.submit(
              () ->
                  new TransactionTemplate(transactions)
                      .executeWithoutResult(
                          tx -> {
                            users.findByIdForUpdate(target.getId()).orElseThrow();
                            locked.countDown();
                            try {
                              assertThat(release.await(10, TimeUnit.SECONDS)).isTrue();
                            } catch (InterruptedException ex) {
                              Thread.currentThread().interrupt();
                              throw new AssertionError(ex);
                            }
                          }));
      try {
        assertThat(locked.await(10, TimeUnit.SECONDS)).isTrue();
        assertThatThrownBy(() -> service.delete(preview))
            .isInstanceOf(PessimisticLockingFailureException.class);
      } finally {
        release.countDown();
      }
      holder.get(10, TimeUnit.SECONDS);
    }
    assertThat(service.inspect(target.getEmail())).isEqualTo(preview);
  }

  @ParameterizedTest
  @ValueSource(booleans = {false, true})
  void associationFirstMakesPhysicalDeletionConfirmationStale(boolean reassignment)
      throws Exception {
    User target = createUser("INSPECTOR", true);
    long equipment = createEquipment();
    Long existingInspection = reassignment ? createInspection(createUser("ADMIN", true)) : null;
    var request = inspectionRequest(equipment, target.getId());
    var preview = service.inspect(target.getEmail());
    assertThat(preview.mode()).isEqualTo(DeletionMode.PHYSICAL);
    var associated = new CountDownLatch(1);
    var commit = new CountDownLatch(1);
    var attempting = new CountDownLatch(1);
    var pid = new AtomicInteger();
    long inspectionId;

    try (var executor = Executors.newVirtualThreadPerTaskExecutor()) {
      var writer =
          executor.submit(
              () ->
                  new TransactionTemplate(transactions)
                      .execute(
                          status -> {
                            long id =
                                reassignment
                                    ? inspectionService.update(existingInspection, request).id()
                                    : inspectionService.save(request).id();
                            associated.countDown();
                            await(commit);
                            return id;
                          }));
      try {
        await(associated);
        var deleter =
            executor.submit(
                () ->
                    assertThatThrownBy(
                            () ->
                                new TransactionTemplate(transactions)
                                    .executeWithoutResult(
                                        status -> {
                                          signalAttempt(attempting, pid);
                                          service.delete(preview);
                                        }))
                        .isInstanceOf(UserDeletionService.TargetChanged.class));
        await(attempting);
        awaitPostgresLock(pid);
        assertThat(deleter.isDone()).isFalse();
        commit.countDown();
        inspectionId = writer.get(10, TimeUnit.SECONDS);
        deleter.get(10, TimeUnit.SECONDS);
      } finally {
        commit.countDown();
      }
    }

    assertThat(inspectionService.findById(inspectionId).userId()).isEqualTo(target.getId());
    assertThat(service.inspect(target.getEmail()).mode()).isEqualTo(DeletionMode.LOGICAL);
  }

  @ParameterizedTest
  @ValueSource(booleans = {false, true})
  void deletionFirstRejectsNewAssociationAndReassignment(boolean logical) throws Exception {
    User target = createUser("INSPECTOR", true);
    User original = createUser("ADMIN", true);
    long equipment = createEquipment();
    Long existingInspection = logical ? createInspection(original) : null;
    Long historicalInspection = logical ? createInspection(target) : null;
    var request = inspectionRequest(equipment, target.getId());
    var preview = service.inspect(target.getEmail());
    var deleted = new CountDownLatch(1);
    var commit = new CountDownLatch(1);
    var attempting = new CountDownLatch(1);
    var pid = new AtomicInteger();
    Long count = jdbc.queryForObject("select count(*) from inspection", Long.class);

    try (var executor = Executors.newVirtualThreadPerTaskExecutor()) {
      var deleter =
          executor.submit(
              () ->
                  new TransactionTemplate(transactions)
                      .executeWithoutResult(
                          status -> {
                            assertThat(service.delete(preview))
                                .isEqualTo(logical ? DeletionMode.LOGICAL : DeletionMode.PHYSICAL);
                            deleted.countDown();
                            await(commit);
                          }));
      try {
        await(deleted);
        var writer =
            executor.submit(
                () ->
                    assertThatThrownBy(
                            () ->
                                new TransactionTemplate(transactions)
                                    .executeWithoutResult(
                                        status -> {
                                          // ロック取得前にキャッシュされた有効状態では担当者を決められない。
                                          assertThat(
                                                  entityManager
                                                      .find(User.class, target.getId())
                                                      .getActive())
                                              .isTrue();
                                          signalAttempt(attempting, pid);
                                          if (logical) {
                                            inspectionService.update(existingInspection, request);
                                          } else {
                                            inspectionService.save(request);
                                          }
                                        }))
                        .isInstanceOf(
                            logical
                                ? IllegalArgumentException.class
                                : ResourceNotFoundException.class));
        await(attempting);
        awaitPostgresLock(pid);
        assertThat(writer.isDone()).isFalse();
        commit.countDown();
        deleter.get(10, TimeUnit.SECONDS);
        writer.get(10, TimeUnit.SECONDS);
      } finally {
        commit.countDown();
      }
    }

    assertThat(jdbc.queryForObject("select count(*) from inspection", Long.class)).isEqualTo(count);
    if (logical) {
      assertThat(inspectionService.findById(existingInspection).userId())
          .isEqualTo(original.getId());
      assertThat(inspectionService.findById(historicalInspection).userId())
          .isEqualTo(target.getId());
      assertThat(service.inspect(target.getEmail()).active()).isFalse();
    } else {
      assertThat(users.existsById(target.getId())).isFalse();
    }
  }

  @Test
  void reassignmentLockTimeoutRollsBackInspectionUpdate() throws Exception {
    User target = createUser("INSPECTOR", true);
    User original = createUser("ADMIN", true);
    long id = createInspection(original);
    var before = inspectionService.findById(id);
    var request = inspectionRequest(createEquipment(), target.getId());
    var locked = new CountDownLatch(1);
    var release = new CountDownLatch(1);

    try (var executor = Executors.newSingleThreadExecutor()) {
      var holder =
          executor.submit(
              () ->
                  new TransactionTemplate(transactions)
                      .executeWithoutResult(
                          status -> {
                            users.findByIdForUpdate(target.getId()).orElseThrow();
                            locked.countDown();
                            await(release);
                          }));
      try {
        await(locked);
        assertThatThrownBy(() -> inspectionService.update(id, request))
            .isInstanceOf(PessimisticLockingFailureException.class);
      } finally {
        release.countDown();
      }
      holder.get(10, TimeUnit.SECONDS);
    }
    assertThat(inspectionService.findById(id)).isEqualTo(before);
    assertThat(service.inspect(target.getEmail()).relatedInspections()).isFalse();
  }

  @Test
  void recordServicePreservesHistoryAndRollsBackWhenAnAssigneeOrResultIsInvalid() {
    User target = createUser("INSPECTOR", true);
    long equipment = createEquipment();
    var form = new InspectionRecordForm();
    form.setInspectionAt(LocalDateTime.now());
    var item = new InspectionRecordItemForm();
    item.setInspectionItemId(createItem(equipment));
    item.setBooleanValue(true);
    form.setItems(List.of(item));
    var result = recordService.save(equipment, target.getId(), form).getFirst();
    var history = recordService.findHistoryDetail(result.inspectionId());

    assertThat(service.delete(service.inspect(target.getEmail()))).isEqualTo(DeletionMode.LOGICAL);
    assertThatThrownBy(() -> recordService.save(equipment, target.getId(), form))
        .isInstanceOf(IllegalArgumentException.class);
    assertThatThrownBy(() -> recordService.save(equipment, Long.MAX_VALUE, form))
        .isInstanceOf(ResourceNotFoundException.class);

    User active = createUser("INSPECTOR", true);
    var missingItem = new InspectionRecordItemForm();
    missingItem.setInspectionItemId(Long.MAX_VALUE);
    form.setItems(List.of(item, missingItem));
    assertThatThrownBy(() -> recordService.save(equipment, active.getId(), form))
        .isInstanceOf(ResourceNotFoundException.class);
    assertThat(recordService.findHistoryByEquipmentId(equipment)).hasSize(1);
    assertThat(recordService.findHistoryDetail(result.inspectionId())).isEqualTo(history);
    assertThat(history.results()).hasSize(1);
  }

  private void signalAttempt(CountDownLatch attempting, AtomicInteger pid) {
    if (System.getProperty("userDeletionTest.postgresPort") != null) {
      jdbc.execute("set local lock_timeout = '5s'");
      pid.set(jdbc.queryForObject("select pg_backend_pid()", Integer.class));
    }
    attempting.countDown();
  }

  private void awaitPostgresLock(AtomicInteger pid) throws InterruptedException {
    if (pid.get() == 0) {
      return;
    }
    long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(3);
    while (System.nanoTime() < deadline) {
      if (Boolean.TRUE.equals(
          jdbc.queryForObject(
              "select cardinality(pg_blocking_pids(?)) > 0", Boolean.class, pid.get()))) {
        return;
      }
      Thread.sleep(10);
    }
    throw new AssertionError("PostgreSQL transaction did not wait on the expected lock.");
  }

  private static void await(CountDownLatch latch) {
    try {
      assertThat(latch.await(10, TimeUnit.SECONDS)).isTrue();
    } catch (InterruptedException ex) {
      Thread.currentThread().interrupt();
      throw new AssertionError(ex);
    }
  }

  private static InspectionRequest inspectionRequest(long equipment, long user) {
    return new InspectionRequest(equipment, user, LocalDateTime.now(), "updated");
  }

  private User createUser(String role, boolean active) {
    User user = new User();
    user.setName("Test user");
    user.setEmail("Target-" + UUID.randomUUID() + "@example.test");
    user.setRole(role);
    user.setPasswordHash("synthetic-test-hash");
    user.setActive(active);
    return users.saveAndFlush(user);
  }

  private long createInspection(User user) {
    jdbc.update(
        """
        insert into inspection (equipment_id, user_id, inspection_at, created_at, updated_at)
        values (?, ?, current_timestamp, current_timestamp, current_timestamp)
        """,
        createEquipment(),
        user.getId());
    return jdbc.queryForObject(
        "select id from inspection where user_id = ?", Long.class, user.getId());
  }

  private long createEquipment() {
    String code = UUID.randomUUID().toString().substring(0, 20);
    jdbc.update(
        """
        insert into equipment (equipment_code, name, active, created_at, updated_at)
        values (?, 'Test equipment', true, current_timestamp, current_timestamp)
        """,
        code);
    return jdbc.queryForObject(
        "select id from equipment where equipment_code = ?", Long.class, code);
  }

  private long createItem() {
    return createItem(createEquipment());
  }

  private long createItem(long equipment) {
    jdbc.update(
        """
        insert into equipment_inspection_item
        (equipment_id, name, type, display_order, active, created_at, updated_at)
        values (?, 'Test item', 'BOOLEAN', 1, true, current_timestamp, current_timestamp)
        """,
        equipment);
    return jdbc.queryForObject(
        "select id from equipment_inspection_item where equipment_id = ?", Long.class, equipment);
  }
}
