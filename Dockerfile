FROM quay.io/openshift/origin-must-gather:4.16

ENV CERT_MANAGER_MUST_GATHER_VERSION=0.0.3

# Save original gather script
RUN mv /usr/bin/gather /usr/bin/gather_original

# Use our gather script in place of the original one
COPY gather_cert-manager.sh /usr/bin/gather

# Make it executable
RUN chmod +x /usr/bin/gather

ENTRYPOINT /usr/bin/gather
