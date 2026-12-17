package com.mae134.equipmentinspection.user;

import com.mae134.equipmentinspection.inspection.InspectionRepository;
import jakarta.validation.Validator;
import jakarta.validation.constraints.Email;
import java.time.LocalDateTime;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
public class UserDeletionService {
  private final UserRepository users;
  private final InspectionRepository inspections;
  private final Validator validator;

  public UserDeletionService(
      UserRepository users, InspectionRepository inspections, Validator validator) {
    this.users = users;
    this.inspections = inspections;
    this.validator = validator;
  }

  @Transactional(readOnly = true)
  public DeletionTarget inspect(String email) {
    User user = users.findByEmail(validateEmail(email)).orElseThrow(TargetMissing::new);
    if (!supportedRole(user.getRole())) {
      throw new InvalidInput();
    }
    return snapshot(user);
  }

  @Transactional
  public DeletionMode delete(DeletionTarget confirmedTarget) {
    User user = users.findByIdForUpdate(confirmedTarget.id()).orElseThrow(TargetMissing::new);
    DeletionTarget current = snapshot(user);
    if (!supportedRole(user.getRole()) || !current.equals(confirmedTarget)) {
      throw new TargetChanged();
    }

    switch (current.mode()) {
      case PHYSICAL -> users.delete(user);
      case LOGICAL -> user.setActive(false);
      case ALREADY_PROCESSED -> {
        return current.mode();
      }
    }
    users.flush();
    return current.mode();
  }

  String validateEmail(String email) {
    String address = email == null ? "" : email.strip();
    if (address.isBlank()
        || address.codePointCount(0, address.length()) > 255
        || !validator.validate(new EmailInput(address)).isEmpty()
        || address.indexOf('@') < 1) {
      throw new InvalidInput();
    }
    return address;
  }

  private DeletionTarget snapshot(User user) {
    boolean related = inspections.existsByUserId(user.getId());
    DeletionMode mode =
        !related
            ? DeletionMode.PHYSICAL
            : user.getActive() ? DeletionMode.LOGICAL : DeletionMode.ALREADY_PROCESSED;
    return new DeletionTarget(
        user.getId(),
        user.getName(),
        user.getEmail(),
        user.getRole(),
        user.getActive(),
        user.getUpdatedAt(),
        mode,
        related);
  }

  static boolean supportedRole(String role) {
    return "ADMIN".equals(role) || "INSPECTOR".equals(role);
  }

  public enum DeletionMode {
    PHYSICAL,
    LOGICAL,
    ALREADY_PROCESSED
  }

  public record DeletionTarget(
      long id,
      String name,
      String email,
      String role,
      boolean active,
      LocalDateTime updatedAt,
      DeletionMode mode,
      boolean relatedInspections) {}

  private record EmailInput(@Email String address) {}

  static final class InvalidInput extends IllegalArgumentException {}

  static final class TargetMissing extends IllegalStateException {}

  static final class TargetChanged extends IllegalStateException {}
}
