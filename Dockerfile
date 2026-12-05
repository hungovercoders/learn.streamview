# AWS Emulator image, as in the AWS Emulator User Guide.
# AWS publishes no ready-made image, so this builds one.
# ARCH is aarch64 on Apple silicon and x86_64 on Intel. The Taskfile sets it.
FROM public.ecr.aws/amazonlinux/amazonlinux:2023-minimal
ARG ARCH=aarch64
ADD https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS/latest/aws-emulator-${ARCH}.rpm /tmp/aws-emulator.rpm
RUN rpm -i /tmp/aws-emulator.rpm && rm /tmp/aws-emulator.rpm \
 && mkdir -p /home/emulator && chown 1000 /home/emulator
USER 1000
ENV HOME=/home/emulator EMULATOR_BIND_ADDRESS=0.0.0.0
ENTRYPOINT ["aws-emulator"]
